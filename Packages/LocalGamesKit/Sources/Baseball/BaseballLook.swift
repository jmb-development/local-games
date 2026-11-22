#if os(iOS)
import RealityKit
import UIKit
import AppUI

/// Spoon Ball's table and props in RealityKit (docs/ART_DIRECTION.md, the Kickabout recipe): the whole toy stands
/// on a walnut kitchen table. The players are toy people (`SpoonBallLook.figure`, BaseballFigureLook.swift).
/// Built once and cached; the scene clones.
@MainActor
enum SpoonBallLook {
    typealias P = SpoonBallPieces

    /// A player's mark on the board in front of their piece (the batter or the pitcher): a chalk token with their
    /// shape in their deep colour, flat on the table like the chalk lines, its top away from the camera. Sits
    /// `distance` out along the piece's +X.
    static func markToken(colorIndex: Int, distance: Float, radius: Float) -> Entity {
        let token = Entity()
        token.name = "markToken"
        token.position = [distance, 0, 0]
        let disc = KitchenProps.model(.generateCylinder(height: 0.06, radius: radius), KitchenMaterial.unlit(KitchenPalette.chalk),
                                      name: "token")
        disc.position = [0, 0.04, 0]
        token.addChild(disc)
        if let ring = KitchenMeshes.ring(radius: radius, width: radius * 0.18) {
            let edge = KitchenProps.model(ring, KitchenMaterial.unlit(PlayerTint(index: colorIndex).hex), name: "tokenEdge")
            edge.position = [0, 0.08, 0]
            token.addChild(edge)
        }
        let symbol = PlayerTint.markSymbol(forIndex: colorIndex)
        if let texture = KitchenTextures.markDecal(symbol: symbol) {
            let size = radius * 1.6
            let decal = KitchenProps.model(.generatePlane(width: size, height: size),
                                           KitchenMaterial.unlitTexture(texture, tint: PlayerTint(buttonIndex: colorIndex).hex,
                                                                        key: symbol),
                                           name: "mark")
            decal.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            decal.position = [0, 0.09, 0]
            token.addChild(decal)
        }
        KitchenProps.castsShadows(token, false)
        return token
    }

    private static var teamRings: [Int: Entity] = [:]

    /// The team ring on the table round a fielder's or runner's foot (`SpoonBallPieces.teamRingRadius`): the
    /// team's deep colour on a wider chalk edge, flat and unlit (it reads on the board, the gingham and in shade),
    /// standing over every flour and chalk line (`SpoonBallPieces.teamRingBandLift`). One mesh in a two-colour
    /// palette (`SpoonBallPieces.teamRingMesh`), so one draw. Built once per team, then cloned (the clones share
    /// its mesh and material).
    static func teamRing(team: Int) -> Entity {
        let t = min(max(team, 0), 1)
        if let proto = teamRings[t] { return proto.clone(recursive: true) }
        let style = TeamColor.spoonBall[t]
        let key = "spoonball-ring-\(t)"
        let material = KitchenTextures.palette(key, colours: [KitchenPalette.chalk, style.deep])
            .map { KitchenMaterial.unlitOpaque($0, key: key) } ?? KitchenMaterial.unlit(style.deep)
        let ring = KitchenProps.model(meshResource(P.teamRingMesh()), material, name: "teamRing")
        ring.position = [0, P.teamRingBandLift, 0]
        KitchenProps.castsShadows(ring, false)
        teamRings[t] = ring
        return ring.clone(recursive: true)
    }

    // MARK: The table

    /// The kitchen table under the toy: oiled walnut boards (the kit's dark wood with its grain, the grain running
    /// across the camera), far wider than any shot sees. Dark enough that the cream linen outfield and the light
    /// cutting-board infield stand out on it, warm enough that the scene never goes dark.
    static func table(min: SIMD2<Float>, max: SIMD2<Float>, y: Float) -> Entity {
        let e = KitchenProps.model(KitchenMeshes.floorQuad(min: min, max: max, y: y, uvSize: 32),
                                   KitchenMaterial.wood(.dark, grain: true, grainRepeats: 1), name: "table")
        KitchenProps.castsShadows(e, false)
        return e
    }

    // MARK: The set (docs/ART_DIRECTION.md: a bread board on a gingham cloth on the counter)

    /// Set-dressing colours not in `KitchenPalette`.
    enum Tint {
        /// The cloth's check: the app's gingham blue, softened so it stays set dressing. Blue because neither
        /// team is blue. Softened less than it was (0.45): at 0.45 and the weave's own mix the check came out
        /// about a third blue, which read as grey on a phone rather than as a blue cloth.
        static let clothCheck = KitchenPalette.ginghamBlue.mixed(with: KitchenPalette.linen, amount: 0.3)
        /// The cloth's hem and the foul tapes: the blue glaze, softened toward linen.
        static let hem = KitchenPalette.glazes[1].mixed(with: KitchenPalette.linen, amount: 0.35)
        /// Milk chocolate (the outfield wall), so the scene keeps no near-black.
        static let chocolate = KitchenPalette.chocolate.mixed(with: KitchenPalette.cookie, amount: 0.3)
        /// The bread board's juice groove.
        static let groove = KitchenPalette.woodLight.mixed(with: KitchenPalette.chocolate, amount: 0.3)
    }

    /// The gingham cloth under the outfield: a square of `side` with a hem showing all round, its top at `top`,
    /// lying square to the axes (the scene turns it to a diamond).
    static func cloth(side: Float, top: Float) -> Entity {
        let holder = Entity()
        holder.name = "cloth"
        let hem = KitchenProps.model(.generateBox(width: side + 3, height: 0.08, depth: side + 3),
                                     KitchenMaterial.matteFood(Tint.hem), name: "hem")
        hem.position = [0, top - 0.09, 0]
        holder.addChild(hem)
        let cloth = KitchenProps.model(.generateBox(width: side, height: 0.1, depth: side), clothMaterial, name: "gingham")
        cloth.position = [0, top - 0.05, 0]
        holder.addChild(cloth)
        KitchenProps.castsShadows(holder, false)
        return holder
    }

    /// A base: a small dinner plate lying on the board (`SpoonBallPieces.baseRadius` round, the kit's plate with
    /// its raised rim), cream ceramic like home's bigger plate, standing on y = 0.
    static func basePlate() -> Entity {
        let e = KitchenProps.plate(unit: P.baseRadius / 13, tint: KitchenPalette.ceramic)
        e.name = "basePlate"
        KitchenProps.castsShadows(e, false)
        return e
    }

    /// The catcher's oven mitt: a linen palm and thumb on a blue cuff, 1.6 wide and 2.0 tall about its origin,
    /// its flat face to the pitcher (-z). Neutral on purpose: the catcher's team colour is on the catcher.
    static func ovenMitt() -> Entity {
        let holder = Entity()
        holder.name = "ovenMitt"
        let linen = KitchenMaterial.linen(tint: KitchenPalette.linen, repeats: 3)
        let ball = MeshResource.generateSphere(radius: 1)
        let palm = KitchenProps.model(ball, linen, name: "palm")
        palm.scale = [0.8, 1.0, 0.35]
        holder.addChild(palm)
        let thumb = KitchenProps.model(ball, linen, name: "thumb")
        thumb.scale = [0.3, 0.42, 0.3]
        thumb.position = [-0.75, -0.15, 0]
        holder.addChild(thumb)
        let cuff = KitchenProps.model(.generateCylinder(height: 0.4, radius: 0.62), KitchenMaterial.matteFood(Tint.hem),
                                      name: "cuff")
        cuff.scale = [1, 1, 0.6]
        cuff.position = [0, -0.85, 0]
        holder.addChild(cuff)
        KitchenProps.castsShadows(holder, false)
        return holder
    }

    // MARK: Surfaces with depth (KitchenSurfaces, docs/ART_DIRECTION.md 8c)

    /// The cloth: gingham woven thread over thread (the check's colour in the threads on top, so a single band is
    /// half coloured and the crossings fully), rounded threads in light and shade, a soft sheen. 24 repeats.
    static var clothMaterial: any RealityKit.Material {
        surface(cloth, roughness: 0.95, repeats: 24, sheen: 0.3, key: "spoonball-cloth")
    }

    /// The bread board: long grain with latewood lines, pores and a few knife marks, a light oiled coat.
    static var boardMaterial: any RealityKit.Material {
        // 2.5 repeats across the 52-unit board (was 1.5): the grain at 1.5 was stretched into broad soft streaks
        // in the close batting and fielding shots; real board grain is fine next to a toy person.
        surface(board, roughness: 0.6, repeats: 2.5, clearcoat: (0.2, 0.4), key: "spoonball-board")
    }

    /// The chocolate wall's face: two raised squares side by side, bevelled down to a darker groove, lit from
    /// the top left, and glossier than food (tempered chocolate shines): roughness 0.35 with a clearcoat.
    static var chocolateMaterial: any RealityKit.Material {
        surface(chocolate, roughness: 0.35, clearcoat: (0.5, 0.15), key: "spoonball-chocolate")
    }

    /// The cookie mound's top: crumb and pits at a few sizes, toasted in patches.
    static var cookieMaterial: any RealityKit.Material {
        surface(cookie, roughness: 0.85, repeats: 2, key: "spoonball-mound")
    }

    private static let cloth = KitchenTextures.SurfaceWork(
        .gingham, base: KitchenPalette.linen, second: KitchenPalette.linen.mixed(with: Tint.clothCheck, amount: 0.75),
        slope: 0.35)
    private static let board = KitchenTextures.SurfaceWork(
        .board, base: KitchenPalette.woodLight,
        second: KitchenPalette.woodLight.mixed(with: KitchenPalette.chocolate, amount: 0.3), slope: 0.25)
    private static let chocolate = KitchenTextures.SurfaceWork(
        .chocolate, base: Tint.chocolate, second: Tint.chocolate.mixed(with: KitchenPalette.chocolate, amount: 0.35),
        slope: 0.45)
    private static let cookie = KitchenTextures.SurfaceWork(
        .cookie, base: KitchenPalette.cookie,
        second: KitchenPalette.cookie.mixed(with: KitchenPalette.chocolate, amount: 0.3), slope: 0.4)

    private static func surface(_ work: KitchenTextures.SurfaceWork, roughness: Float, repeats: Float = 1,
                                clearcoat: (Float, Float)? = nil, sheen: Float? = nil,
                                key: String) -> any RealityKit.Material {
        KitchenMaterial.surface(work.pattern, base: work.base, second: work.second, roughness: roughness,
                                repeats: repeats, clearcoat: clearcoat, sheen: sheen, slope: work.slope, key: key)
    }

    /// Works out the four surfaces' textures ahead, off the main thread (`KitchenTextures.prewarmSurfaces`), so
    /// building the scene doesn't hitch on them. Awaited before the scene is built.
    static func prewarmSurfaces() async {
        await KitchenTextures.prewarmSurfaces([cloth, board, chocolate, cookie])
    }

    private static var panel: ModelEntity?

    /// One panel of the chocolate-bar wall, `width` x `height` x `depth` about its origin, its long face along x.
    /// Every panel shares one mesh and one material.
    /// A few small clusters of cookie crumbs on the cloth at the foot of the chocolate wall, where crumbs
    /// would gather: they give the deep outfield something at the toy's own scale when the camera follows a ball
    /// out there. Five clusters of four (fewer on lower tiers, `GraphicsProfile.propDensity`), one shared rounded
    /// box mesh in two cookie tones, no shadows. Tan and tiny next to a fielder, so never mistaken for the ball.
    static func wallCrumbs() -> Entity {
        let root = Entity()
        root.name = "crumbs"
        let mesh = MeshResource.generateBox(size: 1, cornerRadius: 0.3)
        let tones = [KitchenMaterial.matteFood(KitchenPalette.cookie),
                     KitchenMaterial.matteFood(KitchenPalette.cookie.mixed(with: KitchenPalette.chocolate, amount: 0.25))]
        // Each crumb: offset along the wall and in from it, its size (x, y, z) and a turn.
        let crumbs: [(SIMD2<Float>, SIMD3<Float>, Float)] = [
            ([0, 0], [0.7, 0.4, 0.55], 0.3), ([0.9, 0.5], [0.4, 0.28, 0.35], 1.1),
            ([-0.7, 0.8], [0.3, 0.22, 0.3], 2.0), ([0.3, 1.5], [0.22, 0.16, 0.2], 0.7),
        ]
        let inward = SpoonBallFraming.wallRadius - SpoonBallFraming.wallDepth / 2 - 1.2
        let profile = GraphicsSettings.profile
        for (index, bearing) in [-34.0, -17.0, 3.0, 21.0, 37.0].enumerated() where profile.includesProp(at: index) {
            let cluster = Entity()
            cluster.position = SpoonBallFraming.world(Baseball.polar(Double(inward), bearing),
                                                      height: SpoonBallFraming.placematTop)
            // Local x along the wall, local +z toward home.
            cluster.orientation = simd_quatf(angle: -Float(bearing * .pi / 180), axis: [0, 1, 0])
            for (k, crumb) in crumbs.enumerated() {
                let e = KitchenProps.model(mesh, tones[(index + k) % 2], name: "crumb")
                e.scale = crumb.1
                e.position = [crumb.0.x, crumb.1.y * 0.45, crumb.0.y]
                e.orientation = simd_quatf(angle: crumb.2 + Float(index), axis: [0, 1, 0])
                cluster.addChild(e)
            }
            root.addChild(cluster)
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    static func chocolatePanel(width: Float, height: Float, depth: Float) -> Entity {
        if let panel { return panel.clone(recursive: true) }
        let material = chocolateMaterial
        let e = KitchenProps.model(.generateBox(width: width, height: height, depth: depth, cornerRadius: 0.25), material,
                                   name: "chocolate")
        KitchenProps.castsShadows(e, false)
        panel = e
        return e.clone(recursive: true)
    }

    /// The batter's wooden spoon in light wood, one rigid piece at its one size (`SpoonBallSwing`): lying along +x
    /// from the hands at the origin (a grip ball there), a round handle with a knob behind the hands, and an oval
    /// bowl whose face is to the batting camera, so it reads as a spoon from behind the plate whichever way it
    /// points. The scene builds one and only turns and moves it, never scales it.
    static func spoon() -> Entity {
        typealias S = SpoonBallSwing
        let root = Entity()
        root.name = "spoon"
        let wood = KitchenMaterial.wood(.light)
        let handleLength = S.handleEnd - S.butt
        let shaft = KitchenProps.model(.generateCylinder(height: handleLength, radius: S.handleRadius), wood, name: "handle")
        shaft.orientation = simd_quatf(angle: -.pi / 2, axis: [0, 0, 1])   // along +x
        shaft.position = [S.butt + handleLength / 2, 0, 0]
        root.addChild(shaft)
        let knob = KitchenProps.model(.generateSphere(radius: S.knobRadius), wood, name: "knob")
        knob.position = [S.butt, 0, 0]
        root.addChild(knob)
        let grip = KitchenProps.model(.generateSphere(radius: S.gripRadius), wood, name: "grip")
        root.addChild(grip)
        let bowl = KitchenProps.model(.generateSphere(radius: 1), wood, name: "bowl")
        bowl.scale = S.bowlHalf   // an oval, built once; never changed
        bowl.position = [S.bowlCentre, 0, 0]
        root.addChild(bowl)
        KitchenProps.castsShadows(root, GraphicsSettings.profile.castsKeyShadows)
        return root
    }

    /// A folded tea towel lying on the table: a striped cloth slab, `width` x `depth`, a little thick.
    static func teaTowel(width: Float, depth: Float, stripe: HexColor) -> Entity {
        let texture = KitchenTextures.teaTowelStripe(stripe: stripe)
        let material = KitchenMaterial.printed(texture, fallback: KitchenPalette.linen, key: "teaTowel-\(stripe.rgb)")
        let e = KitchenProps.model(.generateBox(width: width, height: 0.5, depth: depth, cornerRadius: 0.2), material,
                                   name: "teaTowel")
        e.position = [0, 0.25, 0]
        let holder = Entity()
        holder.addChild(e)
        KitchenProps.castsShadows(holder, false)
        return holder
    }
}
#endif
