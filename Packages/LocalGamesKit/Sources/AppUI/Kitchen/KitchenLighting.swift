#if os(iOS)
import CoreGraphics
import RealityKit
import UIKit

/// The standard kitchen lighting rig (docs/ART_DIRECTION.md 8b): a warm key "window" light (the only shadow caster),
/// a cool fill, and a generated image-based light so glaze and steel have something to reflect.
///
///     let rig = KitchenLighting.install(on: root, unit: 1, focus: .zero, span: 900, cameraYaw: 0)
///     // a camera that orbits: rig.aim(cameraYaw: yaw)  (cheap; call when the yaw changes noticeably)
///
/// `cameraYaw` is the horizontal direction from `focus` to the camera, in radians: 0 = the camera sits on the +Z
/// side looking toward -Z (RealityKit's default), pi/2 = on the +X side. The key comes from 35 degrees to the
/// camera's left at 45 degrees up, so shadows fall right and away from the viewer.
///
/// 3D scenes never switch to dark mode; only the SwiftUI chrome does.
///
/// The rig follows the graphics tier (`GraphicsSettings.profile`): the high tier adds a soft warm rim light from
/// behind the table (no shadows) and the longest shadow range; the standard tier keeps key shadows over a shorter
/// range; the low tier drops cast shadows and the image-based light (contact shadows then do the grounding, and
/// are drawn stronger).
@MainActor
public enum KitchenLighting {
    /// Key light colour, intensity (lux), azimuth to camera-left and elevation (degrees).
    ///
    /// Contrast (2026-11-22): the key went up from 3000 and the fill and image-based light down (800, 0.3),
    /// because the scenes read flat and milky on a phone, everything lit about the same. The key-to-fill ratio
    /// goes from 3.75 to about 5.3, so the shaded side of a figure, a mug or a wall is visibly darker than its
    /// lit side while the lit side stays as bright as before. Kickabout, the reference scene, shares these: if it
    /// looks too hard on a phone, move the fill back toward 700 first.
    public static let keyIntensity: Float = 3200
    /// Fill light intensity with image-based light; `fillIntensityNoIBL` without.
    public static let fillIntensity: Float = 600
    /// Fill intensity when the image-based light is off or failed.
    public static let fillIntensityNoIBL: Float = 1300
    /// Key azimuth, degrees to the camera's left.
    public static let keyAzimuth: Float = 35
    /// Key elevation, degrees.
    public static let keyElevation: Float = 45
    /// Fill elevation, degrees (opposite azimuth to the key).
    public static let fillElevation: Float = 22
    /// Image-based light intensity exponent.
    public static let iblExponent: Float = 0.2
    /// Rim light intensity (high tier only), elevation (degrees) and how far (degrees) it sits round from
    /// straight behind the table, toward camera-right, so it rims the side the key leaves in shade.
    public static let rimIntensity: Float = 650
    public static let rimElevation: Float = 28
    public static let rimOffset: Float = 30

    /// The light a scene is lit by. `day` is the warm kitchen of every scene (the default). `night` is the kitchen at
    /// night, lit by the open fridge, the moon through the window and the warm lights under the cabinets: a cool
    /// blue-white key from the same direction (the same shadows), a warm amber fill from the other side so the
    /// shaded sides of things glow warm against the cool lit ones, a cold rim, and a night environment for glaze
    /// and steel to reflect. It is a mood, never darkness: the key stays nearly as strong and the fill is stronger,
    /// so a night scene reads as brightly as a day one (3D scenes never go dark).
    public enum Mood: Sendable, Equatable {
        case day, night
    }

    /// Night key (moonlight and the fridge's glow), fill (the under-cabinet lights) and rim colours and strengths.
    public static let nightKey = HexColor(0xD2DEF5)
    public static let nightKeyIntensity: Float = 3000
    public static let nightFill = HexColor(0xFFC88E)
    public static let nightFillIntensity: Float = 1000
    public static let nightFillIntensityNoIBL: Float = 1500
    public static let nightRim = HexColor(0xBFE3FF)
    public static let nightRimIntensity: Float = 800
    /// The night environment's colours: a deep blue overhead, a pale cool window, the warm counter below.
    public static let nightSky = HexColor(0x5A6C96)
    public static let nightZenith = HexColor(0x34406A)
    public static let nightWindow = HexColor(0xE4EEFF)
    public static let nightBounce = HexColor(0x9C7550)

    /// Set false to skip the generated image-based light (key + fill only, fill raised to 1300, ceramic roughness
    /// 0.45). The IBL initialisers are new; verify on device before relying on them.
    public static var usesImageBasedLight = true

    /// The installed lights.
    @MainActor
    public final class Rig {
        /// The warm key light (casts shadows).
        public let key: DirectionalLight
        /// The cool fill light (no shadows).
        public let fill: DirectionalLight
        /// The warm rim light from behind the table (no shadows), or nil below the high tier.
        public let rim: DirectionalLight?
        /// The entity carrying `ImageBasedLightComponent`, or nil without IBL.
        public let environment: Entity?
        /// Where the lights aim.
        public var focus: SIMD3<Float>
        /// Scene size used for shadow range and light placement.
        public let span: Float
        /// The mood it is lit for (`apply`).
        public private(set) var mood: Mood = .day
        /// The camera yaw it was last aimed for (the environment is drawn for it).
        private var cameraYaw: Float = 0

        init(key: DirectionalLight, fill: DirectionalLight, rim: DirectionalLight? = nil, environment: Entity?,
             focus: SIMD3<Float>, span: Float) {
            self.key = key
            self.fill = fill
            self.rim = rim
            self.environment = environment
            self.focus = focus
            self.span = span
        }

        /// Re-aims key and fill for a camera at `cameraYaw` (radians, see `KitchenLighting`).
        public func aim(cameraYaw: Float) {
            self.cameraYaw = cameraYaw
            KitchenLighting.place(key, yaw: cameraYaw - KitchenLighting.radians(KitchenLighting.keyAzimuth),
                                  elevation: KitchenLighting.keyElevation, focus: focus, distance: span)
            KitchenLighting.place(fill, yaw: cameraYaw - KitchenLighting.radians(KitchenLighting.keyAzimuth) + .pi,
                                  elevation: KitchenLighting.fillElevation, focus: focus, distance: span)
            if let rim {
                KitchenLighting.place(rim, yaw: cameraYaw + .pi + KitchenLighting.radians(KitchenLighting.rimOffset),
                                      elevation: KitchenLighting.rimElevation, focus: focus, distance: span)
            }
        }

        /// Relights the scene for `mood`: the key, fill and rim colours and strengths, and the environment glaze and
        /// steel reflect. Cheap; call it when a scene of a different mood is built (a no-op if it already is).
        public func apply(_ mood: Mood) {
            guard mood != self.mood else { return }
            self.mood = mood
            let night = mood == .night
            key.light.color = (night ? KitchenLighting.nightKey : KitchenPalette.keyLight).uiColor
            key.light.intensity = night ? KitchenLighting.nightKeyIntensity : KitchenLighting.keyIntensity
            fill.light.color = (night ? KitchenLighting.nightFill : KitchenPalette.fillLight).uiColor
            if environment == nil {
                fill.light.intensity = night ? KitchenLighting.nightFillIntensityNoIBL : KitchenLighting.fillIntensityNoIBL
            } else {
                fill.light.intensity = night ? KitchenLighting.nightFillIntensity : KitchenLighting.fillIntensity
            }
            rim?.light.color = (night ? KitchenLighting.nightRim : KitchenPalette.window).uiColor
            rim?.light.intensity = night ? KitchenLighting.nightRimIntensity : KitchenLighting.rimIntensity
            if let environment, let resource = KitchenLighting.environmentResource(cameraYaw: cameraYaw, mood: mood) {
                environment.components.set(ImageBasedLightComponent(source: .single(resource),
                                                                    intensityExponent: KitchenLighting.iblExponent))
            }
        }

        /// Makes `entity`'s hierarchy receive the image-based light (no-op without IBL). `install` already does
        /// this for `root`; call it for model roots that live outside `root`.
        public func receive(_ entity: Entity) {
            guard let environment else { return }
            entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: environment))
        }
    }

    /// Adds key, fill and (when available) the image-based light to `root` and returns the rig.
    /// - Parameters:
    ///   - unit: the size of 1 cm in this scene (Spoon Ball about 0.01, Racing / Kickabout about 1).
    ///   - focus: the point the lights aim at (the middle of the table).
    ///   - span: about the size of the play area in scene units (shadow range is `span * 1.3` on the high tier,
    ///     `span * 1.1` on standard; none on low).
    ///   - cameraYaw: the camera's horizontal direction from `focus` (radians).
    @discardableResult
    public static func install(on root: Entity, unit: Float, focus: SIMD3<Float>, span: Float, cameraYaw: Float) -> Rig {
        let profile = GraphicsSettings.profile
        let key = DirectionalLight()
        key.name = "KitchenKeyLight"
        key.light.color = KitchenPalette.keyLight.uiColor
        key.light.intensity = keyIntensity
        if profile.castsKeyShadows {
            key.shadow = DirectionalLightComponent.Shadow(maximumDistance: max(span * profile.shadowRange, unit * 10),
                                                          depthBias: 1.5)
        }
        root.addChild(key)

        let fill = DirectionalLight()
        fill.name = "KitchenFillLight"
        fill.light.color = KitchenPalette.fillLight.uiColor
        fill.light.intensity = fillIntensity
        root.addChild(fill)

        var rim: DirectionalLight?
        if profile.rimLight {
            let light = DirectionalLight()
            light.name = "KitchenRimLight"
            light.light.color = KitchenPalette.window.uiColor
            light.light.intensity = rimIntensity
            root.addChild(light)
            rim = light
        }

        var environment: Entity?
        if usesImageBasedLight, profile.imageBasedLight, let resource = environmentResource(cameraYaw: cameraYaw) {
            let ibl = Entity()
            ibl.name = "KitchenEnvironment"
            ibl.components.set(ImageBasedLightComponent(source: .single(resource), intensityExponent: iblExponent))
            root.addChild(ibl)
            root.components.set(ImageBasedLightReceiverComponent(imageBasedLight: ibl))
            environment = ibl
        } else {
            fill.light.intensity = fillIntensityNoIBL
            if KitchenMaterial.ceramicRoughness < 0.45 {
                KitchenMaterial.ceramicRoughness = 0.45
            }
        }

        let rig = Rig(key: key, fill: fill, rim: rim, environment: environment, focus: focus, span: max(span, unit))
        rig.aim(cameraYaw: cameraYaw)
        return rig
    }

    // MARK: Environment

    private static var environmentCache: [Int: EnvironmentResource] = [:]
    private static var nightEnvironmentCache: [Int: EnvironmentResource] = [:]

    /// The generated environment: a 128 x 64 equirectangular image with the `wall` colours overhead, a bright
    /// `window` patch at the key light's direction and the warm `tableBounce` below the horizon. Cached per 15
    /// degrees of camera yaw. Nil if creation fails.
    public static func environmentResource(cameraYaw: Float, mood: Mood = .day) -> EnvironmentResource? {
        let bucket = Int((radiansToDegrees(cameraYaw) / 15).rounded())
        let night = mood == .night
        if let hit = night ? nightEnvironmentCache[bucket] : environmentCache[bucket] { return hit }
        guard let image = environmentImage(keyYaw: Float(bucket) * radians(15) - radians(keyAzimuth), mood: mood),
              let resource = try? EnvironmentResource(equirectangular: image,
                                                      withName: "KitchenEnvironment\(night ? "Night" : "")\(bucket)")
        else { return nil }
        if night { nightEnvironmentCache[bucket] = resource } else { environmentCache[bucket] = resource }
        return resource
    }

    /// The environment image (exposed for previews and tests on device). At `night` the sky is a deep blue, the
    /// window patch a pale cool moonlight and the counter below the warm amber of the under-cabinet lights.
    public static func environmentImage(keyYaw: Float, mood: Mood = .day) -> CGImage? {
        let night = mood == .night
        let wall = night ? nightSky : KitchenPalette.wall, zenith = night ? nightZenith : KitchenPalette.wallZenith
        let bounce = night ? nightBounce : KitchenPalette.tableBounce
        let windowLight = night ? nightWindow : KitchenPalette.window
        let w = 128, h = 64
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let W = CGFloat(w), H = CGFloat(h)
        // CoreGraphics origin is bottom-left: y = H is the zenith row, y = 0 the nadir.
        let sky = [wall.uiColor.cgColor, zenith.uiColor.cgColor] as CFArray
        if let g = CGGradient(colorsSpace: nil, colors: sky, locations: [0, 1]) {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: H / 2, width: W, height: H / 2))
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: H / 2), end: CGPoint(x: 0, y: H), options: [])
            ctx.restoreGState()
        }
        let ground = [bounce.uiColor.cgColor,
                      bounce.mixed(with: KitchenPalette.chocolate, amount: 0.4).uiColor.cgColor] as CFArray
        if let g = CGGradient(colorsSpace: nil, colors: ground, locations: [0, 1]) {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H / 2))
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: H / 2), end: CGPoint(x: 0, y: 0), options: [])
            ctx.restoreGState()
        }
        // The window: a soft bright patch at the key's direction, 45 degrees up. Longitude 0 (u = 0.5) is taken as
        // -Z; verify on device and adjust `keyYaw` if highlights sit on the wrong side.
        var u = 0.5 + CGFloat(keyYaw) / (2 * .pi)
        u -= floor(u)
        let centre = CGPoint(x: u * W, y: H * 0.75)
        let window = [windowLight.uiColor(alpha: 1).cgColor, windowLight.uiColor(alpha: 0).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: nil, colors: window, locations: [0, 1]) {
            for dx in [-W, 0, W] {   // wrap around the seam
                let c = CGPoint(x: centre.x + dx, y: centre.y)
                ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: H * 0.28, options: [])
            }
        }
        return ctx.makeImage()
    }

    // MARK: Helpers

    static func radians(_ degrees: Float) -> Float { degrees * .pi / 180 }
    static func radiansToDegrees(_ r: Float) -> Float { r * 180 / .pi }

    /// Places a directional light on the sphere around `focus` (horizontal direction `yaw`, `elevation` degrees
    /// up) and points it at `focus`.
    static func place(_ light: DirectionalLight, yaw: Float, elevation: Float, focus: SIMD3<Float>, distance: Float) {
        let e = radians(elevation)
        let dir = SIMD3<Float>(sin(yaw) * cos(e), sin(e), cos(yaw) * cos(e))
        light.look(at: focus, from: focus + dir * distance, relativeTo: light.parent)
    }
}
#endif
