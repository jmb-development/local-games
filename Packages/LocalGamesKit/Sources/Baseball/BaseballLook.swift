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
