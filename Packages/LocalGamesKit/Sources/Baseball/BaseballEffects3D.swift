#if os(iOS)
import RealityKit
import UIKit
import AppUI
import RealtimeKit

/// Draws Spoon Ball's feel (`SpoonBallFeel`, docs/ART_DIRECTION.md "Feel"): the bursts of crumbs, flour puffs and
/// sprinkles, the rings of a throw into a glove, the contact flash, the glint on a pitch nearing the zone, and a
/// fly ball's landing marker. Everything is built once in `init` from fixed pools sized by the graphics tier
/// (`GraphicsProfile.particles`) and only moved, scaled, faded and switched on and off each frame: no entity,
/// mesh or material is made after set-up, and a burst that finds its pool full simply draws fewer pieces. None
/// casts a shadow. What shows, where and for how long is all decided by `SpoonBallFeel` (unit-tested); this only
/// draws it.
@MainActor
final class SpoonBallEffects {
    typealias F = SpoonBallFraming
    typealias Feel = SpoonBallFeel

    let root: Entity

    /// Crumbs (contact, a drop): little rounded cookie and crust blocks that tumble and fall.
    private let crumbs: [ModelEntity]
    /// Flour puffs: soft round spots that always face the camera, swell and fade.
    private let puffs: [ModelEntity]
    /// Sprinkles from the jar: little glazed rods in the four glaze colours, spinning.
    private let sprinkles: [ModelEntity]
    /// Rings spreading on the table round a glove on a bag (a throw arriving).
    private let rings: [Entity]
    /// The contact flash: a quick bright spot at the spoon (butter on a Perfect, chalk otherwise).
    private let flash: ModelEntity
    private let flashButter: any RealityKit.Material
    private let flashChalk: any RealityKit.Material
    private var flashIsButter = false
    /// The glint on a pitch nearing the zone: a four-point star by the tomato. The holder faces the camera; the
    /// star inside it turns about the view axis.
    private let glint: Entity
    private let star: ModelEntity
    /// The landing marker: a dashed chalk ring on a dark edge with a dot in the middle, lying on the table.
    private let landing: Entity

    /// Pool sizes at full (the tier scales them).
    static let crumbPool = 24
    static let puffPool = 28
    static let sprinklePool = 30
    static let ringPool = 3

    init() {
        let profile = GraphicsSettings.profile
        let root = Entity()
        root.name = "feel"

        let crumbMesh = MeshResource.generateBox(size: 1, cornerRadius: 0.22)
        let crumbMaterials: [any RealityKit.Material] = [
            KitchenMaterial.matteFood(KitchenPalette.cookie),
            KitchenMaterial.matteFood(KitchenPalette.crust),
            KitchenMaterial.matteFood(KitchenPalette.cookie.mixed(with: KitchenPalette.chocolate, amount: 0.25)),
        ]
        crumbs = (0..<profile.particles(SpoonBallEffects.crumbPool)).map { k in
            SpoonBallEffects.piece(crumbMesh, crumbMaterials[k % crumbMaterials.count], into: root)
        }

        let plane = MeshResource.generatePlane(width: 1, height: 1)
        let spot = KitchenTextures.softSpot()
        let puffMaterial: any RealityKit.Material = spot.map {
            KitchenMaterial.unlitTexture($0, tint: KitchenPalette.chalk, key: "spoonball-puff")
        } ?? KitchenMaterial.unlit(KitchenPalette.chalk, opacity: 0.6)
        puffs = (0..<profile.particles(SpoonBallEffects.puffPool)).map { _ in
            let e = SpoonBallEffects.piece(plane, puffMaterial, into: root)
            e.components.set(BillboardComponent())
            return e
        }

        let rod = MeshResource.generateBox(width: 1, height: 0.3, depth: 0.3, cornerRadius: 0.14)
        let glazes: [any RealityKit.Material] = KitchenPalette.glazes.map { KitchenMaterial.glazedFood($0) }
        sprinkles = (0..<profile.particles(SpoonBallEffects.sprinklePool)).map { k in
            SpoonBallEffects.piece(rod, glazes[k % glazes.count], into: root)
        }

        let ringEdge = KitchenMeshes.ring(radius: 1, width: 0.2, segments: 40)
        let ringLine = KitchenMeshes.ring(radius: 1, width: 0.1, segments: 40)
        rings = (0..<SpoonBallEffects.ringPool).map { _ in
            let holder = Entity()
            if let ringEdge {
                let e = ModelEntity(mesh: ringEdge, materials: [KitchenMaterial.unlit(KitchenPalette.rubber, opacity: 0.35)])
                e.position = [0, 0.03, 0]
                holder.addChild(e)
            }
            if let ringLine {
                let e = ModelEntity(mesh: ringLine, materials: [KitchenMaterial.unlit(KitchenPalette.chalk)])
                e.position = [0, 0.05, 0]
                holder.addChild(e)
            }
            KitchenProps.castsShadows(holder, false)
            holder.isEnabled = false
            root.addChild(holder)
            return holder
        }

        if let spot {
            flashButter = KitchenMaterial.unlitTexture(spot, tint: KitchenPalette.butter, key: "spoonball-flash")
            flashChalk = KitchenMaterial.unlitTexture(spot, tint: KitchenPalette.chalk, key: "spoonball-flash")
        } else {
            flashButter = KitchenMaterial.unlit(KitchenPalette.butter, opacity: 0.8)
            flashChalk = KitchenMaterial.unlit(KitchenPalette.chalk, opacity: 0.8)
        }
        let flash = SpoonBallEffects.piece(plane, flashChalk, into: root)
        flash.components.set(BillboardComponent())
        self.flash = flash

        let starMaterial: any RealityKit.Material = SpoonBallEffects.starTexture().map {
            KitchenMaterial.unlitTexture($0, tint: KitchenPalette.butter, key: "spoonball-glint")
        } ?? KitchenMaterial.unlit(KitchenPalette.butter, opacity: 0.8)
        let glint = Entity()
        glint.components.set(BillboardComponent())
        glint.isEnabled = false
        root.addChild(glint)
        let star = ModelEntity(mesh: plane, materials: [starMaterial])
        star.components.set(DynamicLightShadowComponent(castsShadow: false))
        glint.addChild(star)
        self.glint = glint
        self.star = star

        // The landing marker (unit radius; scaled each frame): a dark edge so it reads on the pale cloth, twelve
        // chalk dashes round it (a dashed ring says "here, soon", unlike the solid glove rings), and a chalk dot.
        let landing = Entity()
        if let edge = KitchenMeshes.ring(radius: 1, width: 0.24, segments: 48) {
            let e = ModelEntity(mesh: edge, materials: [KitchenMaterial.unlit(KitchenPalette.rubber, opacity: 0.4)])
            e.position = [0, 0.02, 0]
            landing.addChild(e)
        }
        let dash = MeshResource.generateBox(width: 0.3, height: 0.01, depth: 0.11, cornerRadius: 0.005)
        let chalk = KitchenMaterial.chalk()
        for k in 0..<12 {
            let a = Float(k) / 12 * 2 * .pi
            let e = ModelEntity(mesh: dash, materials: [chalk])
            e.position = [sin(a), 0.05, cos(a)]
            e.orientation = simd_quatf(angle: a + .pi / 2, axis: [0, 1, 0])
            landing.addChild(e)
        }
        let dot = ModelEntity(mesh: .generateCylinder(height: 0.01, radius: 0.16), materials: [chalk])
        dot.position = [0, 0.05, 0]
        landing.addChild(dot)
        KitchenProps.castsShadows(landing, false)
        landing.isEnabled = false
        root.addChild(landing)
        self.landing = landing
        self.root = root
    }

    private static func piece(_ mesh: MeshResource, _ material: any RealityKit.Material, into root: Entity) -> ModelEntity {
        let e = ModelEntity(mesh: mesh, materials: [material])
        e.components.set(DynamicLightShadowComponent(castsShadow: false))
        e.isEnabled = false
        root.addChild(e)
        return e
    }

    /// A soft four-point star (a glint of light on the tomato's skin), chalk on clear, drawn once.
    private static func starTexture() -> TextureResource? {
        KitchenTextures.cached("spoonball-glint-star") { ctx, s in
            let c = CGPoint(x: s / 2, y: s / 2)
            let long = s * 0.48, waist = s * 0.07
            let path = CGMutablePath()
            for k in 0..<8 {
                let a = CGFloat(k) * .pi / 4
                let r = k % 2 == 0 ? long : waist
                let p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(KitchenPalette.chalk.uiColor.cgColor)
            ctx.fillPath()
            // A round bright core.
            ctx.setFillColor(KitchenPalette.chalk.uiColor.cgColor)
            let core = s * CGFloat(Feel.glintCore)
            ctx.fillEllipse(in: CGRect(x: c.x - core, y: c.y - core, width: core * 2, height: core * 2))
        }
    }

    // MARK: Per frame

    /// Draws `bursts` (`SpoonBallFeelWatch.bursts`) this frame. `eye`: the camera, so nothing is drawn where the
    /// tomato isn't (the toy-scale batting shot hides what is behind the plate, `SpoonBallFraming.drawsBall`).
    func update(bursts: [Feel.Burst], still: Bool, eye: SIMD3<Float>) {
        let scale = GraphicsSettings.profile.particleScale
        var usedCrumbs = 0, usedPuffs = 0, usedSprinkles = 0, usedRings = 0
        var flashShown = false
        for burst in bursts where burst.isLive && F.drawsBall(at: burst.at, eye: eye) {
            let n = Feel.count(burst, still: still, particleScale: scale)
            for k in 0..<n {
                let entity: ModelEntity
                switch burst.kind.piece {
                case .crumb:
                    guard usedCrumbs < crumbs.count else { continue }
                    entity = crumbs[usedCrumbs]
                    usedCrumbs += 1
                case .puff:
                    guard usedPuffs < puffs.count else { continue }
                    entity = puffs[usedPuffs]
                    usedPuffs += 1
                case .sprinkle:
                    guard usedSprinkles < sprinkles.count else { continue }
                    entity = sprinkles[usedSprinkles]
                    usedSprinkles += 1
                }
                let p = Feel.particle(k, of: burst, still: still)
                entity.position = burst.at + p.offset
                entity.scale = SIMD3(repeating: max(p.size, 0.001))
                if burst.kind.piece != .puff {
                    entity.orientation = simd_quatf(angle: p.spin, axis: Self.tumbleAxes[k % Self.tumbleAxes.count])
                }
                Self.fade(entity, p.opacity)
                if !entity.isEnabled { entity.isEnabled = true }
            }
            if let ring = Feel.ring(burst), usedRings < rings.count {
                let holder = rings[usedRings]
                usedRings += 1
                holder.position = burst.at
                holder.scale = SIMD3(repeating: ring.radius * burst.size)
                Self.fade(holder, ring.opacity)
                if !holder.isEnabled { holder.isEnabled = true }
            }
            if !flashShown, let pop = Feel.flash(burst) {
                flashShown = true
                let butter = burst.strength >= 0.85
                if butter != flashIsButter {
                    flashIsButter = butter
                    flash.model?.materials = [butter ? flashButter : flashChalk]
                }
                flash.position = burst.at
                flash.scale = SIMD3(repeating: pop.size * burst.size * (still ? 0.7 : 1))
                Self.fade(flash, pop.opacity)
                if !flash.isEnabled { flash.isEnabled = true }
            }
        }
        Self.disable(crumbs, from: usedCrumbs)
        Self.disable(puffs, from: usedPuffs)
        Self.disable(sprinkles, from: usedSprinkles)
        for k in usedRings..<rings.count where rings[k].isEnabled { rings[k].isEnabled = false }
        if !flashShown, flash.isEnabled { flash.isEnabled = false }
    }

    /// The glint on the pitch (`SpoonBallFeel.pitchGlint`, 0 hides it) at the tomato's `ball` (world), drawn
    /// `radius` across. Turns slowly as it swells (still under Reduce Motion), to the upper left of the ball.
    func updateGlint(_ amount: Float, ball: SIMD3<Float>?, radius: Float, time: Double, still: Bool) {
        guard amount > 0.01, let ball else {
            if glint.isEnabled { glint.isEnabled = false }
            return
        }
        // Beside the ball, never over it (`Feel.glintPlacement`): the ball must be plain at the moment to swing.
        let place = Feel.glintPlacement(amount: amount)
        glint.position = ball + place.offset * radius
        glint.scale = SIMD3(repeating: radius * place.size)
        // The holder faces the camera along its +z; turning the star about z spins it in the view.
        let turn: Float = still ? 0.3 : 0.3 + Float(time.truncatingRemainder(dividingBy: 6)) * 1.1
        star.orientation = simd_quatf(angle: turn, axis: [0, 0, 1])
        Self.fade(glint, place.opacity)
        if !glint.isEnabled { glint.isEnabled = true }
    }

    /// The landing marker (`SpoonBallFeel.landingMarker`) at `spot` on the table, `radius` across at full size,
    /// or hidden (nil).
    func updateLanding(_ marker: (spot: SIMD3<Float>, size: Float, opacity: Float)?, radius: Float) {
        guard let marker else {
            if landing.isEnabled { landing.isEnabled = false }
            return
        }
        landing.position = marker.spot
        landing.scale = SIMD3(repeating: radius * marker.size)
        Self.fade(landing, marker.opacity)
        if !landing.isEnabled { landing.isEnabled = true }
    }

    // MARK: Helpers

    /// Axes the crumbs and sprinkles tumble about (fixed, so nothing is worked out per frame).
    private static let tumbleAxes: [SIMD3<Float>] = [
        simd_normalize(SIMD3<Float>(1, 0.6, 0.3)), simd_normalize(SIMD3<Float>(-0.4, 1, 0.5)),
        simd_normalize(SIMD3<Float>(0.3, -0.5, 1)), simd_normalize(SIMD3<Float>(0.8, 0.2, -0.6)),
    ]

    /// Sets an entity's opacity, only when it changed enough to see.
    private static func fade(_ entity: Entity, _ opacity: Float) {
        let o = min(max(opacity, 0), 1)
        if let now = entity.components[OpacityComponent.self]?.opacity, abs(now - o) < 0.01 { return }
        entity.components.set(OpacityComponent(opacity: o))
    }

    private static func disable(_ pool: [ModelEntity], from start: Int) {
        guard start < pool.count else { return }
        for k in start..<pool.count where pool[k].isEnabled { pool[k].isEnabled = false }
    }
}
#endif
