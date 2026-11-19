#if os(iOS)
import RealityKit
import UIKit
import AppUI

/// Spoon Ball's pieces and table in RealityKit (docs/ART_DIRECTION.md, the Kickabout recipe): the Tomatoes are
/// salt shakers and the Basils pepper mills, the same pieces Table Kickabout plays with, in the Spoon Ball team
/// colours; and the whole toy stands on a walnut kitchen table. Built once and cached; the scene clones.
@MainActor
enum SpoonBallLook {
    typealias P = SpoonBallPieces

    private static var pieces: [String: Entity] = [:]

    /// A team's table piece standing on y = 0 and facing +X. The returned entity holds one child named "body"
    /// (lean, bob and tip that; it carries the scale), which holds the parts. No faces: the front shows as the
    /// salt's spout or the mill's crank, and a cream chevron on the body.
    ///
    /// Salt (Tomatoes): a deep-red foot, a glazed tomato-red ceramic body, a steel dome cap with a rosette of holes
    /// and a spout. Mill (Basils): a deep-green foot, a basil-green painted body with the cream band, a light wooden
    /// cap and knob and a steel crank with a wooden handle.
    static func piece(team: Int) -> Entity {
        let t = min(max(team, 0), 1)
        let key = "piece-\(t)-\(KitchenMaterial.quality.rawValue)-\(GraphicsSettings.tier.rawValue)"
        if let proto = pieces[key] { return proto.clone(recursive: true) }
        let style = TeamColor.spoonBall[t]
        let kind = P.kind(team: t)
        let root = Entity()
        root.name = kind == .saltShaker ? "saltShaker" : "pepperMill"
        let body = Entity()
        body.name = "body"
        body.scale = SIMD3(repeating: P.scale(kind))
        root.addChild(body)

        let deep = KitchenMaterial.toyPaintDeep(style.deep)
        let cream = KitchenMaterial.enamel(tint: KitchenPalette.ceramic)
        let steel = KitchenMaterial.steel
        let wood = KitchenMaterial.wood(.light)
        func lathe(_ profile: [SIMD2<Float>], _ material: any RealityKit.Material, _ name: String) {
            body.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: profile, segments: 28), material, name: name))
        }

        switch kind {
        case .saltShaker:
            lathe(P.saltFoot, deep, "foot")
            lathe(P.saltBody, KitchenMaterial.ceramic(tint: style.bright), "shaker")
            lathe(P.saltCap, steel, "cap")
            let spout = P.saltSpout
            let tube = KitchenProps.model(.generateCylinder(height: spout.length, radius: spout.radius), steel, name: "spout")
            tube.orientation = simd_quatf(angle: -(.pi / 2 - spout.tilt), axis: [0, 0, 1])
            tube.position = [spout.centre.x, spout.centre.y, 0]
            body.addChild(tube)
            if GraphicsSettings.profile.materials > .simple {
                let holes = P.saltHoles
                let mesh = MeshResource.generateSphere(radius: holes.radius)
                let dark = KitchenMaterial.unlit(KitchenPalette.rubber)
                let top = KitchenProps.model(mesh, dark, name: "hole")
                top.position = [0, (P.saltCap.last?.y ?? 36) - 0.55, 0]
                body.addChild(top)
                for k in 0..<holes.count {
                    let a = Float(k) / Float(holes.count) * 2 * .pi
                    let hole = KitchenProps.model(mesh, dark, name: "hole")
                    hole.position = [cos(a) * holes.ring, holes.ringHeight - 0.45, sin(a) * holes.ring]
                    body.addChild(hole)
                }
            }
        case .pepperMill:
            lathe(P.millFoot, deep, "foot")
            lathe(P.millBody, KitchenMaterial.toyPaint(style.bright), "mill")
            if style.hasCreamBand {
                lathe(P.millBand, KitchenMaterial.toyPaint(KitchenPalette.ceramic), "band")
            }
            lathe(P.millCap, wood, "cap")
            let crank = P.millCrank
            let arm = KitchenProps.model(.generateBox(width: crank.reach, height: crank.thickness, depth: crank.width,
                                                      cornerRadius: crank.thickness * 0.4), steel, name: "crank")
            arm.position = [crank.reach / 2, crank.height, 0]
            body.addChild(arm)
            let handle = KitchenProps.model(.generateCylinder(height: crank.handleHeight, radius: crank.handleRadius), wood,
                                            name: "handle")
            handle.position = [crank.reach - crank.handleRadius - 0.3,
                               crank.height + crank.thickness / 2 + crank.handleHeight / 2 - 0.3, 0]
            body.addChild(handle)
        }

        // The chevron: two short cream bars meeting in an upward point on the front of the body, each laid along
        // the curve so it hugs the surface.
        let chevron = P.chevron(kind)
        let slope: Float = 0.7
        let bar = MeshResource.generateBox(width: 1.8, height: chevron.thickness, depth: chevron.bar,
                                           cornerRadius: min(0.8, chevron.thickness * 0.35))
        for side in [-1, 1] as [Float] {
            let half = chevron.bar / 2
            let z = side * half * cos(slope)
            let y = chevron.apex - half * sin(slope)
            let around = asin(min(max(z / chevron.surface, -1), 1))
            let r = chevron.surface - 0.25
            let e = KitchenProps.model(bar, cream, name: "chevron")
            e.position = [r * cos(around), y, r * sin(around)]
            e.orientation = simd_quatf(angle: -around, axis: [0, 1, 0]) * simd_quatf(angle: side * slope, axis: [1, 0, 0])
            body.addChild(e)
        }

        KitchenProps.castsShadows(root, true)
        pieces[key] = root
        return root.clone(recursive: true)
    }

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
    /// standing over every flour and chalk line (`SpoonBallPieces.teamRingEdgeLift`). Built once per team, then
    /// cloned (the clones share its meshes and materials).
    static func teamRing(team: Int) -> Entity {
        let t = min(max(team, 0), 1)
        if let proto = teamRings[t] { return proto.clone(recursive: true) }
        let holder = Entity()
        holder.name = "teamRing"
        let style = TeamColor.spoonBall[t]
        let r = P.teamRingRadius
        if let edge = KitchenMeshes.ring(radius: r, width: P.teamRingEdge) {
            let e = KitchenProps.model(edge, KitchenMaterial.unlit(KitchenPalette.chalk, opacity: 0.85), name: "teamRingEdge")
            e.position = [0, P.teamRingEdgeLift, 0]
            holder.addChild(e)
        }
        if let band = KitchenMeshes.ring(radius: r, width: P.teamRingWidth) {
            let e = KitchenProps.model(band, KitchenMaterial.unlit(style.deep), name: "teamRingBand")
            e.position = [0, P.teamRingBandLift, 0]
            holder.addChild(e)
        }
        KitchenProps.castsShadows(holder, false)
        teamRings[t] = holder
        return holder.clone(recursive: true)
    }

    // MARK: The table

    /// The kitchen table under the toy: oiled walnut boards (the kit's dark wood with its grain, the grain running
    /// across the camera), far wider than any shot sees. Dark enough that the cream linen outfield and the light
    /// cutting-board infield stand out on it, warm enough that the scene never goes dark.
    static func table(min: SIMD2<Float>, max: SIMD2<Float>, y: Float) -> Entity {
        let e = KitchenProps.model(KitchenMeshes.floorQuad(min: min, max: max, y: y, uvSize: 60),
                                   KitchenMaterial.wood(.dark, grain: true, grainRepeats: 1), name: "table")
        KitchenProps.castsShadows(e, false)
        return e
    }

    // MARK: The set (docs/ART_DIRECTION.md: a bread board on a gingham cloth on the counter)

    /// Set-dressing colours not in `KitchenPalette`.
    enum Tint {
        /// The cloth's check: the app's gingham blue, softened so it stays set dressing. Blue because neither
        /// team is blue.
        static let clothCheck = KitchenPalette.ginghamBlue.mixed(with: KitchenPalette.linen, amount: 0.45)
        /// The cloth's hem and the foul tapes: the blue glaze, softened toward linen.
        static let hem = KitchenPalette.glazes[1].mixed(with: KitchenPalette.linen, amount: 0.35)
        /// The cut face of a slice of toast.
        static let crumb = KitchenPalette.woodRaw.mixed(with: KitchenPalette.chalk, amount: 0.35)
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
        let cloth = KitchenProps.model(.generateBox(width: side, height: 0.1, depth: side),
                                       KitchenMaterial.gingham(check: Tint.clothCheck, repeats: 24), name: "gingham")
        cloth.position = [0, top - 0.05, 0]
        holder.addChild(cloth)
        KitchenProps.castsShadows(holder, false)
        return holder
    }

    /// A slice of toast for a base: a crust slab with a pale face, 4.4 across and 0.58 tall, standing on y = 0.
    static func toast() -> Entity {
        let holder = Entity()
        holder.name = "toast"
        let crust = KitchenProps.model(.generateBox(width: 4.4, height: 0.5, depth: 4.4, cornerRadius: 0.24),
                                       KitchenMaterial.matteFood(KitchenPalette.crust), name: "crust")
        crust.position = [0, 0.25, 0]
        holder.addChild(crust)
        let face = KitchenProps.model(.generateBox(width: 3.6, height: 0.08, depth: 3.6, cornerRadius: 0.03),
                                      KitchenMaterial.matteFood(Tint.crumb), name: "crumb")
        face.position = [0, 0.54, 0]
        holder.addChild(face)
        KitchenProps.castsShadows(holder, false)
        return holder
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

    /// The chocolate bar's face: milk chocolate with two raised squares side by side, each with a lighter top
    /// and left edge and a darker bottom and right edge. One texture for every wall panel.
    static func chocolateTexture() -> TextureResource? {
        let base = Tint.chocolate
        let light = base.mixed(with: KitchenPalette.cookie, amount: 0.25)
        let dark = base.mixed(with: KitchenPalette.chocolate, amount: 0.25)
        return KitchenTextures.cached("spoonball-chocolate") { ctx, s in
            ctx.setFillColor(base.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            let margin = s * 0.08, bevel = s * 0.035
            for k in 0..<2 {
                let pip = CGRect(x: CGFloat(k) * s / 2 + margin / 2, y: margin, width: s / 2 - margin,
                                 height: s - 2 * margin)
                // The shaded edges (the origin is bottom-left): dark below and to the right, light above and left.
                ctx.setFillColor(dark.uiColor.cgColor)
                ctx.addPath(CGPath(roundedRect: pip, cornerWidth: bevel * 1.5, cornerHeight: bevel * 1.5, transform: nil))
                ctx.fillPath()
                ctx.setFillColor(light.uiColor.cgColor)
                let lit = CGRect(x: pip.minX, y: pip.minY + bevel, width: pip.width - bevel, height: pip.height - bevel)
                ctx.addPath(CGPath(roundedRect: lit, cornerWidth: bevel * 1.5, cornerHeight: bevel * 1.5, transform: nil))
                ctx.fillPath()
                ctx.setFillColor(base.uiColor.cgColor)
                let top = pip.insetBy(dx: bevel, dy: bevel)
                ctx.addPath(CGPath(roundedRect: top, cornerWidth: bevel, cornerHeight: bevel, transform: nil))
                ctx.fillPath()
            }
        }
    }

    private static var panel: ModelEntity?

    /// One panel of the chocolate-bar wall, `width` x `height` x `depth` about its origin, its long face along x.
    /// Every panel shares one mesh and one material.
    static func chocolatePanel(width: Float, height: Float, depth: Float) -> Entity {
        if let panel { return panel.clone(recursive: true) }
        let material = KitchenMaterial.printed(chocolateTexture(), fallback: Tint.chocolate, key: "spoonball-chocolate")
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
