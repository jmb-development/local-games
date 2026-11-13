#if os(iOS)
import SwiftUI
import RealityKit
import UIKit
import GameCore
import AppUI

/// Fixed colours of the Bumper Pan kitchen (docs/ART_DIRECTION.md 9): a seasoned cast-iron pan with a warmer lip,
/// heat as a terracotta-to-butter glow where the safe middle has shrunk away, melted butter, a cast-iron weight
/// and a jelly pickup. The 3D world never follows dark mode; only the HUD does.
enum BumperColors {
    /// The kitchen wall behind the 3D scene, so letterboxing never flashes.
    static let backdrop = KitchenPalette.wall.color
    /// The seasoned cooking surface: cast iron lifted a little toward steel so pieces and shadows read on it.
    static let iron = KitchenPalette.castIron.mixed(with: KitchenPalette.steel, amount: 0.2)
    /// The lip and the outside of the pan: a warmer iron.
    static let ironRim = KitchenPalette.castIron.mixed(with: KitchenPalette.woodDark, amount: 0.22)
        .mixed(with: KitchenPalette.steel, amount: 0.12)
    /// The cast-iron pickup and band.
    static let ironPickup = KitchenPalette.castIron.mixed(with: KitchenPalette.steel, amount: 0.08)
    /// Heat: butter nearest the middle, terracotta further out, a deep ember at the wall.
    static let heatInner = KitchenPalette.butter
    static let heatMiddle = KitchenPalette.terracottaPot.mixed(with: KitchenPalette.butter, amount: 0.25)
    static let heatOuter = KitchenPalette.tomato.mixed(with: KitchenPalette.chocolate, amount: 0.22)
    /// The jelly pickup (a muted raspberry glaze, not a player colour).
    static let jelly = KitchenPalette.glazes[2].mixed(with: KitchenPalette.tomato, amount: 0.35)
    /// HUD tints for the pickups (deep enough for a readable label).
    static let ironHUD = Color(buttonPaletteIndex: 4)
    static let jellyHUD = Color(buttonPaletteIndex: 7)
}

/// Builds the Bumper Pan pieces once from the shared kitchen kit plus a few recipes of its own (the seasoned iron
/// with an oily sheen, the heat glow, the butter puddle). Everything is cached: nothing here runs per frame.
@MainActor
enum BumperLook {
    private static var materials: [String: any RealityKit.Material] = [:]
    private static var meshes: [String: MeshResource] = [:]

    // MARK: Materials

    /// Seasoned cast iron: dark, part metallic, with an oily clearcoat sheen that catches the window light. On the
    /// detailed tier a fine stone-like normal detail gives it a cast texture. Simple material on low phones.
    static func castIron(_ colour: HexColor, roughness: Float = 0.42, detailRepeats: Float = 0) -> any RealityKit.Material {
        let quality = KitchenMaterial.quality
        let key = "iron-\(colour.rgb)-\(roughness)-\(detailRepeats)-\(quality.rawValue)"
        if let hit = materials[key] { return hit }
        let material: any RealityKit.Material
        if quality == .simple {
            material = SimpleMaterial(color: colour.uiColor, roughness: .float(roughness), isMetallic: false)
        } else {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: colour.uiColor)
            m.roughness = .init(floatLiteral: roughness)
            m.metallic = .init(floatLiteral: 0.55)
            m.clearcoat = .init(floatLiteral: 0.5)
            m.clearcoatRoughness = .init(floatLiteral: 0.22)
            if quality == .detailed, detailRepeats > 0, let normal = KitchenTextures.detailNormal(.stone) {
                m.normal = .init(texture: KitchenTextures.repeating(normal))
                m.textureCoordinateTransform = .init(scale: [detailRepeats, detailRepeats])
            }
            material = m
        }
        materials[key] = material
        return material
    }

    /// The heat glow under the safe surface: an unlit radial gradient, hot terracotta in the middle darkening to
    /// a deep ember at the rim. Only the ring outside the (shrinking) safe surface shows, so the exposed metal
    /// reads as hot against the dark seasoned iron. No butter yellow here: that colour belongs to the slippery
    /// puddle, and the bright butter-to-terracotta band sits on the live edge instead (`edgeGlow`).
    static func heatGlow() -> any RealityKit.Material {
        if let hit = materials["heat"] { return hit }
        let material: any RealityKit.Material
        if let texture = KitchenTextures.cached("bumper-heat-2", draw: { ctx, s in
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            let colours = [BumperColors.heatMiddle, BumperColors.heatMiddle, BumperColors.heatOuter,
                           BumperColors.heatOuter.mixed(with: KitchenPalette.chocolate, amount: 0.3)]
                .map { $0.uiColor.cgColor } as CFArray
            let stops: [CGFloat] = [0, 0.3, 0.78, 1]
            guard let gradient = CGGradient(colorsSpace: space, colors: colours, locations: stops) else { return }
            let c = CGPoint(x: s / 2, y: s / 2)
            ctx.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: s / 2,
                                   options: [])
        }) {
            material = KitchenMaterial.unlitTexture(texture, opacity: 0.95, key: "bumper-heat-2")
        } else {
            material = KitchenMaterial.unlit(BumperColors.heatMiddle)
        }
        materials["heat"] = material
        return material
    }

    /// Melted butter: an irregular puddle drawn once, so it reads as a slick hazard on the dark iron, not as a
    /// stain: a deeper crust-coloured rim, a nearly opaque butter pool inside it and two cream sheen lines. Its
    /// extent matches `Bumper.butterRadius` (the plane is 2.5 x that across, the blobs reach 0.4 of it). Unlit,
    /// so it reads the same on every tier.
    static func butterPuddle() -> any RealityKit.Material {
        if let hit = materials["butter"] { return hit }
        let material: any RealityKit.Material
        if let texture = KitchenTextures.cached("bumper-butter-2", draw: { ctx, s in
            // A few overlapping blobs filled once (their union), so the overlaps are not darker.
            let blobs: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.5, 0.5, 0.40, 0.36), (0.36, 0.56, 0.24, 0.22), (0.64, 0.42, 0.25, 0.24), (0.52, 0.66, 0.22, 0.18),
            ]
            func union(inset: CGFloat) -> CGPath {
                let path = CGMutablePath()
                for (x, y, rx, ry) in blobs {
                    let w = max(rx - inset, 0.01), h = max(ry - inset, 0.01)
                    path.addEllipse(in: CGRect(x: (x - w) * s, y: (y - h) * s, width: 2 * w * s, height: 2 * h * s))
                }
                return path
            }
            // The rim: the whole puddle in a deeper, cooked butter.
            ctx.addPath(union(inset: 0))
            ctx.setFillColor(KitchenPalette.butter.mixed(with: KitchenPalette.crust, amount: 0.45).uiColor(alpha: 0.95).cgColor)
            ctx.fillPath(using: .winding)
            // The pool inside it.
            ctx.addPath(union(inset: 0.035))
            ctx.setFillColor(KitchenPalette.butter.uiColor(alpha: 0.95).cgColor)
            ctx.fillPath(using: .winding)
            // The sheen: two soft cream arcs across the upper part of the puddle.
            ctx.setStrokeColor(KitchenPalette.chalk.uiColor(alpha: 0.8).cgColor)
            ctx.setLineCap(.round)
            ctx.setLineWidth(s * 0.04)
            ctx.addArc(center: CGPoint(x: s * 0.5, y: s * 0.48), radius: s * 0.26, startAngle: 0.35 * .pi,
                       endAngle: 0.72 * .pi, clockwise: false)
            ctx.strokePath()
            ctx.setLineWidth(s * 0.025)
            ctx.addArc(center: CGPoint(x: s * 0.5, y: s * 0.48), radius: s * 0.18, startAngle: 0.42 * .pi,
                       endAngle: 0.6 * .pi, clockwise: false)
            ctx.strokePath()
        }) {
            material = KitchenMaterial.unlitTexture(texture, key: "bumper-butter-2")
        } else {
            material = KitchenMaterial.unlit(KitchenPalette.butter, opacity: 0.9)
        }
        materials["butter"] = material
        return material
    }

    /// The hot band on the safe surface's edge: a flat ring of radius 1 (scaled to the live radius), a soft
    /// stripe that is butter-bright in its middle and fades to clear terracotta at both edges. It sits just under
    /// the surface's top, so only its outer half shows: the brightest heat right where the edge is, fading out
    /// over the exposed metal. Nil-safe: an empty entity if the mesh fails.
    static func edgeGlow() -> Entity {
        let material: any RealityKit.Material
        if let hit = materials["edge"] {
            material = hit
        } else {
            if let texture = KitchenTextures.cached("bumper-edge", draw: { ctx, s in
                let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
                // Symmetric across the stripe, so it does not matter which way the ring's v runs.
                let colours = [BumperColors.heatMiddle.uiColor(alpha: 0).cgColor,
                               BumperColors.heatMiddle.uiColor(alpha: 0.85).cgColor,
                               BumperColors.heatInner.uiColor(alpha: 1).cgColor,
                               BumperColors.heatMiddle.uiColor(alpha: 0.85).cgColor,
                               BumperColors.heatMiddle.uiColor(alpha: 0).cgColor] as CFArray
                let stops: [CGFloat] = [0, 0.3, 0.5, 0.7, 1]
                guard let gradient = CGGradient(colorsSpace: space, colors: colours, locations: stops) else { return }
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: s), options: [])
            }) {
                material = KitchenMaterial.unlitTexture(texture, key: "bumper-edge")
            } else {
                material = KitchenMaterial.unlit(BumperColors.heatMiddle, opacity: 0.8)
            }
            materials["edge"] = material
        }
        // Inner 0.9, outer 1.1 of the radius: the visible outer half is 0.1 r wide (28 at the full pan, 6 at the
        // smallest middle).
        let ring = KitchenProps.model(mesh("edge-glow") { KitchenMeshes.ring(radius: 1, width: 0.2, segments: 96) },
                                      material, name: "edgeGlow")
        ring.components.set(DynamicLightShadowComponent(castsShadow: false))
        let root = Entity()
        root.name = "edge"
        root.addChild(ring)
        return root
    }

    /// The name tag over another player's toy: a cream capsule with their shape mark and their name in large
    /// bold rounded type, edged in their deep colour, drawn once per player and shown as a billboard `height`
    /// scene units tall (width follows the name). The avatar is already printed on the toy, so the tag carries
    /// only what must be read. Nil if rendering fails.
    static func nameTag(for player: PlayerInfo, height: Float) -> ModelEntity? {
        let deep = PlayerTint(index: player.colorIndex, shade: .deep).hex.color
        let content = HStack(spacing: 10) {
            PlayerMarkBadge(colorIndex: player.colorIndex, size: 40)
            // Rendered at its natural width (the renderer proposes no size), so very long names are cut short.
            Text(player.name.count > 14 ? String(player.name.prefix(13)) + "…" : player.name)
                .font(.system(size: 50, weight: .bold, design: .rounded))
                .foregroundStyle(DesignTokens.Ink.primary.light.color)
                .lineLimit(1)
        }
        .padding(.leading, 14)
        .padding(.trailing, 22)
        .frame(height: 76)
        .background(DesignTokens.Surface.card.light.color, in: Capsule())
        .overlay { Capsule().strokeBorder(deep, lineWidth: 5) }
        .padding(2)
        .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage, image.height > 0, let texture = KitchenTextures.texture(image) else { return nil }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        let aspect = Float(image.width) / Float(image.height)
        let tag = ModelEntity(mesh: .generatePlane(width: height * aspect, height: height), materials: [material])
        tag.name = "nameTag"
        tag.components.set(BillboardComponent())
        tag.components.set(DynamicLightShadowComponent(castsShadow: false))
        return tag
    }

    /// A player's avatar printed on a chalk disc (the sticker on top of their toy), drawn once per player. Unlit and
    /// see-through outside the disc. Nil if rendering fails.
    static func avatarSticker(for player: PlayerInfo) -> (any RealityKit.Material)? {
        let content = ZStack {
            Circle().fill(KitchenPalette.chalk.color)
            PlayerAvatarView(player: player, size: 112)
        }
        .frame(width: 128, height: 128)
        .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage, let texture = KitchenTextures.texture(image) else { return nil }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        return material
    }

    // MARK: Meshes

    static func mesh(_ key: String, _ build: () -> MeshResource?) -> MeshResource? {
        if let hit = meshes[key] { return hit }
        guard let made = build() else { return nil }
        meshes[key] = made
        return made
    }

    // MARK: The pan

    /// The frying pan, its floor at y = 0: a lathe body (flat floor flaring up to a rolled lip at
    /// `BumperStage.lipRadius`), the heat glow lying on the floor, the safe cooking surface over it (returned
    /// separately, scaled with the shrinking radius) and a long handle (iron neck, dark wooden grip) toward the
    /// left and a little back, out of the thumbs' way.
    static func pan() -> (pan: Entity, surface: Entity) {
        let root = Entity()
        root.name = "pan"
        let floor = Float(Bumper.panRadius)
        let lip = Float(BumperStage.lipRadius)
        let ironBody = castIron(BumperColors.ironRim, roughness: 0.38)
        // Outside bottom, outer wall, the rolled lip, inner flare, then the inner floor (front faces outward and up).
        var profile: [SIMD2<Float>] = [[0, -8], [floor - 10, -8], [floor + 6, -6], [floor + 14, -2]]
        profile += [[lip - 4, 26], [lip, 30], [lip + 0.5, 32], [lip - 1, 33.5], [lip - 4, 33], [lip - 6, 31]]
        profile += [[floor + 18, 6], [floor + 6, 1], [floor, 0], [floor, 0], [0, 0]]
        root.addChild(KitchenProps.model(mesh("pan-body") { KitchenMeshes.lathe(profile: profile, segments: 72) },
                                         ironBody, name: "body"))

        // The heat glow, just above the floor (only the ring outside the safe surface shows).
        let glow = KitchenProps.model(mesh("pan-glow") { .generatePlane(width: 2 * floor + 4, depth: 2 * floor + 4) },
                                      heatGlow(), name: "heat")
        glow.position = [0, 1, 0]
        root.addChild(glow)

        // The safe surface: a thin disc of the seasoned iron, its top at `surfaceHeight`, scaled with the radius.
        let surface = Entity()
        surface.name = "surface"
        let disc = KitchenProps.model(mesh("pan-surface") { .generateCylinder(height: 1, radius: floor) },
                                      castIron(BumperColors.iron, roughness: 0.4, detailRepeats: 9), name: "surfaceDisc")
        disc.position = [0, Float(BumperStage.surfaceHeight) - 0.5, 0]
        surface.addChild(disc)
        root.addChild(surface)

        // The handle, built along +X from the lip, then turned toward the left and slightly back.
        let handle = Entity()
        handle.name = "handle"
        let neck = KitchenProps.model(mesh("pan-neck") { .generateBox(width: 90, height: 11, depth: 18, cornerRadius: 4) },
                                      ironBody, name: "neck")
        neck.position = [lip + 32, 26, 0]
        neck.orientation = simd_quatf(angle: 0.12, axis: [0, 0, 1])
        handle.addChild(neck)
        let grip = KitchenProps.model(mesh("pan-grip") { .generateBox(width: 200, height: 20, depth: 30, cornerRadius: 9) },
                                      KitchenMaterial.wood(.dark, grain: true, grainRepeats: 2), name: "grip")
        grip.position = [lip + 168, 40, 0]
        grip.orientation = simd_quatf(angle: 0.08, axis: [0, 0, 1])
        handle.addChild(grip)
        let rivet = KitchenMaterial.steelBrushed
        for z in [-6, 6] as [Float] {
            let r = KitchenProps.model(mesh("pan-rivet") { .generateSphere(radius: 3) }, rivet, name: "rivet")
            r.position = [lip - 2, 24, z]
            handle.addChild(r)
        }
        handle.orientation = simd_quatf(angle: .pi - 0.26, axis: [0, 1, 0])
        root.addChild(handle)
        KitchenProps.castsShadows(root, false)
        return (root, surface)
    }

    /// The hob under the pan, its top plate at `BumperStage.hobTop`: a brushed-steel plate with a cast-iron grate
    /// (four bars, the pan resting on them) and three cream control knobs on the right-hand strip. Sits on a
    /// worktop at y = hobTop - 8.
    static func hob() -> Entity {
        let root = Entity()
        root.name = "hob"
        let top = Float(BumperStage.hobTop)
        let plate = KitchenProps.model(mesh("hob-plate") { .generateBox(width: 860, height: 10, depth: 800, cornerRadius: 10) },
                                       KitchenMaterial.steelBrushed, name: "plate")
        plate.position = [0, top - 5, -10]
        root.addChild(plate)
        let grate = castIron(BumperColors.ironPickup, roughness: 0.7)
        let barX = mesh("hob-barX") { .generateBox(width: 760, height: 12, depth: 14, cornerRadius: 4) }
        let barZ = mesh("hob-barZ") { .generateBox(width: 14, height: 12, depth: 720, cornerRadius: 4) }
        for z in [-150, 150] as [Float] {
            let bar = KitchenProps.model(barX, grate, name: "grate")
            bar.position = [0, top + 6, z - 10]
            root.addChild(bar)
        }
        for x in [-170, 170] as [Float] {
            let bar = KitchenProps.model(barZ, grate, name: "grate")
            bar.position = [x, top + 6, -10]
            root.addChild(bar)
        }
        let knob = KitchenMaterial.enamel(tint: KitchenPalette.ceramic)
        let knobMesh = mesh("hob-knob") { .generateCylinder(height: 12, radius: 15) }
        let tickMesh = mesh("hob-tick") { .generateBox(width: 3, height: 1, depth: 14, cornerRadius: 0.5) }
        for (k, z) in ([-70, 10, 90] as [Float]).enumerated() {
            let e = KitchenProps.model(knobMesh, knob, name: "knob")
            e.position = [392, top + 6, z]
            let tick = KitchenProps.model(tickMesh, KitchenMaterial.unlit(KitchenPalette.rubber), name: "tick")
            tick.position = [0, 6.6, -4]
            e.addChild(tick)
            e.orientation = simd_quatf(angle: Float(k) * 0.7 - 0.5, axis: [0, 1, 0])
            root.addChild(e)
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// The worktop round the hob: pale flecked stone, far wider than the camera ever sees, at `y`.
    static func worktop(y: Float) -> Entity {
        KitchenProps.model(KitchenMeshes.floorQuad(min: [-2600, -2200], max: [2600, 1600], y: y, uvSize: 260),
                           KitchenMaterial.stone(), name: "worktop")
    }

    /// Set dressing on the worktop either side of the hob, never in front of the pan: a wooden spoon resting on
    /// the left, a salt shaker behind it, a bowl of lemons back right and a folded tea towel front right. Thinned
    /// on lower tiers. `y` is the worktop's height.
    static func props(y: Float) -> Entity {
        let root = Entity()
        root.name = "props"
        let profile = GraphicsSettings.profile
        func place(_ index: Int, _ e: Entity, _ x: Float, _ z: Float, yaw: Float = 0, lift: Float = 0) {
            guard profile.includesProp(at: index) else { return }
            e.position = [x, y + lift, z]
            if yaw != 0 { e.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
            root.addChild(e)
        }
        place(0, KitchenProps.woodenSpoon(unit: 10), -560, 190, yaw: 0.55)
        let lemons = Entity()
        lemons.addChild(KitchenProps.bowl(unit: 8, tint: KitchenPalette.glazes[1]))
        for (k, offset) in ([SIMD3<Float>(-14, 16, 6), SIMD3<Float>(16, 18, -4)]).enumerated() {
            let lemon = KitchenProps.lemon(unit: 7)
            lemon.position = offset
            lemon.orientation = simd_quatf(angle: Float(k) * 1.3 + 0.4, axis: [0, 1, 0])
            lemons.addChild(lemon)
        }
        place(1, lemons, 560, -250)
        place(2, teaTowel(), 575, 175, yaw: -0.18)
        place(3, KitchenProps.saltShaker(unit: 9), -540, -280)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A folded tea towel: a soft rounded slab printed with the kit's stripe.
    static func teaTowel() -> Entity {
        let material = KitchenMaterial.printed(KitchenTextures.teaTowelStripe(), fallback: KitchenPalette.linen,
                                               key: "bumper-towel")
        let towel = KitchenProps.model(mesh("towel") { .generateBox(width: 210, height: 7, depth: 140, cornerRadius: 3) },
                                       material, name: "towel")
        towel.position = [0, 3.5, 0]
        let root = Entity()
        root.addChild(towel)
        return root
    }

    // MARK: Pickups

    /// The cast-iron pickup: a small kitchen weight with a loop handle, standing on y = 0.
    static func ironPickup() -> Entity {
        let root = Entity()
        let iron = castIron(BumperColors.ironPickup, roughness: 0.6)
        let profile: [SIMD2<Float>] = [[0, 0], [12, 0], [13, 1.5], [13, 9], [11, 12.5], [0, 13]]
        root.addChild(KitchenProps.model(mesh("weight") { KitchenMeshes.lathe(profile: profile, segments: 28) }, iron,
                                         name: "weight"))
        let loop = KitchenProps.model(mesh("weight-loop") { KitchenMeshes.torus(major: 6, minor: 2, sweep: 1.2 * .pi) },
                                      iron, name: "loop")
        loop.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        loop.position = [0, 13, 0]
        root.addChild(loop)
        return root
    }

    /// The jelly pickup: a ridged jelly from a mould, in a raspberry glaze (see-through where the tier allows).
    static func jellyPickup() -> Entity {
        let profile: [SIMD2<Float>] = [[0, 0], [13, 0], [13.5, 2.5], [11.5, 5], [12.5, 7.5], [10, 10.5], [11, 12.5],
                                       [7.5, 15.5], [3, 17], [0, 17.2]]
        let root = Entity()
        root.addChild(KitchenProps.model(mesh("jelly") { KitchenMeshes.lathe(profile: profile, segments: 32) },
                                         KitchenMaterial.glazedFood(BumperColors.jelly, opacity: 0.82), name: "jelly"))
        return root
    }

    // MARK: The toy

    /// One player's wind-up toy, at its collision size (the scene draws it `BumperStage.toyDrawScale` larger),
    /// facing +X with its centre on the origin and its skirt on y = 0: a rubbery bumper
    /// skirt in the player's deep colour, a lacquered dome in their bright colour, a cream nose at the front and a
    /// steel winding key at the back (child "key", turned about +X as it rolls). The parts that turn with the
    /// heading are under "heading"; the avatar sticker goes on top separately so it stays upright.
    static func toy(colorIndex: Int) -> (heading: Entity, key: Entity, ironBand: Entity, jellyRing: Entity) {
        let heading = Entity()
        heading.name = "heading"
        let r = Float(Bumper.puckRadius)
        let skirt: [SIMD2<Float>] = [[0, 0.5], [r - 4, 0.5], [r - 1, 1.5], [r, 4], [r, 8], [r - 1.5, 10], [0, 10]]
        heading.addChild(KitchenProps.model(mesh("toy-skirt") { KitchenMeshes.lathe(profile: skirt, segments: 32) },
                                            KitchenMaterial.toyPaintDeep(player: colorIndex), name: "skirt"))
        let dome: [SIMD2<Float>] = [[r - 2, 9], [r - 2.4, 14], [r - 4.5, 19], [r - 8, 22], [r - 11, 22.9], [0, 23.2]]
        heading.addChild(KitchenProps.model(mesh("toy-dome") { KitchenMeshes.lathe(profile: dome, segments: 32) },
                                            KitchenMaterial.toyPaint(player: colorIndex), name: "dome"))
        let nose = KitchenProps.model(mesh("toy-nose") { .generateSphere(radius: 4) },
                                      KitchenMaterial.enamel(tint: KitchenPalette.ceramic), name: "nose")
        nose.scale = [1.2, 0.8, 1]
        nose.position = [r - 1, 8, 0]
        heading.addChild(nose)

        // The winding key: a shaft out of the back and a loop bow, turning about the shaft.
        let key = Entity()
        key.name = "key"
        key.position = [-(r - 2), 15, 0]
        let steel = KitchenMaterial.steel
        let shaft = KitchenProps.model(mesh("toy-shaft") { .generateCylinder(height: 9, radius: 1.5) }, steel, name: "shaft")
        shaft.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        shaft.position = [-4, 0, 0]
        key.addChild(shaft)
        let bow = KitchenProps.model(mesh("toy-bow") { KitchenMeshes.torus(major: 4.2, minor: 1.3) }, steel, name: "bow")
        bow.position = [-12, 0, 0]
        key.addChild(bow)
        heading.addChild(key)

        // Cast iron: a dark iron band round the dome. Jelly: a raspberry ring round the skirt. Both hidden at first.
        let band: [SIMD2<Float>] = [[r + 0.6, 8.5], [r + 0.4, 14.5], [r - 1.8, 18], [r - 2.2, 18], [r - 2.2, 8.5]]
        let ironBand = KitchenProps.model(mesh("toy-iron") { KitchenMeshes.lathe(profile: band, segments: 32) },
                                          castIron(BumperColors.ironPickup, roughness: 0.55), name: "ironBand")
        ironBand.isEnabled = false
        heading.addChild(ironBand)
        let jellyRing = KitchenProps.model(mesh("toy-jelly") { KitchenMeshes.torus(major: r + 1, minor: 4.5, segments: 32) },
                                           KitchenMaterial.glazedFood(BumperColors.jelly), name: "jellyRing")
        jellyRing.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        jellyRing.position = [0, 5, 0]
        jellyRing.isEnabled = false
        heading.addChild(jellyRing)
        return (heading, key, ironBand, jellyRing)
    }

    /// The sticker plane for the top of a toy (22 across, lying flat, image top toward -Z).
    static func stickerMesh() -> MeshResource? {
        mesh("toy-sticker") { .generatePlane(width: 23, height: 23) }
    }
}
#endif
