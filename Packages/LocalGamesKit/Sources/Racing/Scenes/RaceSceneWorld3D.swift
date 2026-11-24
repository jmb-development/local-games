#if os(iOS)
import Foundation
import RealityKit
import AppUI
import GameCore
import RealtimeKit

/// The shared 3D part of every scene track (`RaceScene`), built by `Race3DScene` in place of the classic toy
/// track: the road stretch by stretch in what it is made of (wood, a chopping board, steel, china, a tablecloth,
/// a grate, suds...), low rails where it has walls, sheer sides down to the worktop where it is open, water or
/// suds in its gaps, the drifting platforms, every timed hazard with its warning (a shadow that grows and darkens
/// and a glow that throbs faster, about a second before it acts), and the tongs that pick up karts that fell.
///
/// What makes each scene its own place (the groceries, the pans, the plates, the giant hands) is its art
/// (`RaceSceneArt`), found by the scene's `art` key in its cup's art file. The art can also give any hazard or
/// platform its own model and motion; anything it leaves alone gets the shared look here.
@MainActor
final class RaceSceneWorld3D {
    let course: RaceCourse
    let scene: RaceSceneCourse
    let root = Entity()
    let art: RaceSceneArt
    let kit: RaceSceneKit

    private struct HazardRig {
        let trap: RaceSceneCourse.Trap
        let object: Entity
        let shadow: Entity
        let glow: Entity
        /// The glow's resting size.
        let glowSize: SIMD3<Float>
        /// The art moves `object` itself.
        let custom: Bool
    }

    private struct RaftRig {
        let raft: RaceSceneCourse.Raft
        let entity: Entity
    }

    private struct Tongs {
        let root: Entity
        let left: Entity
        let right: Entity
    }

    private var hazards: [HazardRig] = []
    /// What the road is, segment by segment (for the verge scatter, built with the art).
    private var plan: RaceRoadPlan?
    private var rafts: [RaftRig] = []
    private var tongRigs: [PlayerID: Tongs] = [:]
    private var tongsSeen = Set<PlayerID>()

    init(course: RaceCourse, scene: RaceSceneCourse, theme: RaceTheme, frame f: RaceTrackPieces.Frame,
         parent: Entity) {
        self.course = course
        self.scene = scene
        art = RaceSceneArt.make(scene.scene.art)
        kit = RaceSceneKit(course: course, scene: scene, theme: theme, frame: f, root: root)
        parent.addChild(root)
        buildRoad(f, theme: theme)
        buildRafts()
        buildHazards()
    }

    /// The scene's own set dressing (one stage of the world's staged build).
    func buildArt() {
        if let plan {
            // Crumbs, droplets, clover and the like on the verges (`RaceSceneDressing`).
            root.addChild(RaceSceneDressing.scatter(kit.frame, plan: plan, seed: Int(scene.lapLength.rounded()),
                                                    density: GraphicsSettings.profile.propDensity))
        }
        art.build(in: kit)
    }

    // MARK: The road

    private func buildRoad(_ f: RaceTrackPieces.Frame, theme: RaceTheme) {
        let n = f.count
        guard n >= 3 else { return }
        let top = Race3DScene.deckTop
        let hw = f.halfWidth
        let wall = RaceTrackShape.railInner(halfWidth: hw)
        // What each segment is (looked up at its middle).
        let mids = (0..<n).map { i -> Double in
            let a = f.along[i], b = i + 1 < n ? f.along[i + 1] : f.lap
            return (a + b) / 2
        }
        let sections = mids.map { scene.stretch(atDistance: $0)?.section }
        let plan = RaceRoadPlan(looks: sections.map { $0?.surface.look ?? .deck },
                                gaps: sections.map { $0?.isGap ?? false },
                                thickness: sections.map { $0?.thickness },
                                left: sections.map { $0?.left ?? .wall },
                                right: sections.map { $0?.right ?? .wall },
                                heights: f.heights)
        self.plan = plan
        let looks = plan.looks, gaps = plan.gaps, thickness = plan.thickness
        let cup = scene.scene.cup
        func add(_ mesh: MeshResource?, _ material: any RealityKit.Material) {
            guard let mesh else { return }
            let e = ModelEntity(mesh: mesh, materials: [material])
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            root.addChild(e)
        }
        let heights = f.heights
        for look in Set(looks) where look == .grass {
            // A lawn: the road is a mown path laid along the travel (light and dark mower bands, worn tyre lines,
            // bare earth), the verges long dark rough, so road and off-road tell apart at a glance.
            let base = RaceSceneKit.colour(.grass, theme: theme)
            let path = RaceSceneSurfaces.lawnMaterial(RaceSceneSurfaces.mownPath(base), key: "path-\(base.rgb)",
                                                      flat: base.mixed(with: KitchenPalette.butter, amount: 0.25))
            add(RaceSceneDressing.alongStrip(f, from: -hw, to: hw, y: top, length: RaceSceneSurfaces.pathLength,
                                             keep: { looks[$0] == look && !gaps[$0] }), path)
            let rough = RaceSceneSurfaces.lawnMaterial(RaceSceneSurfaces.rough(base), key: "rough-\(base.rgb)",
                                                       flat: base.mixed(with: KitchenPalette.felt, amount: 0.35))
            for side in [-1.0, 1.0] {
                add(Race3DScene.strip(f.points, f.rights, from: side < 0 ? -wall : hw, to: side < 0 ? -hw : wall,
                                      y: top - 0.3, heights: heights,
                                      segments: { looks[$0] == look && plan.walled($0, side) },
                                      uvScale: 1 / RaceSceneSurfaces.roughTile), rough)
            }
            add(Race3DScene.strip(f.points, f.rights, from: -wall, to: wall, y: 1.2, heights: nil,
                                  segments: { looks[$0] == look && gaps[$0] }, uvScale: 1 / RaceSceneSurfaces.roughTile),
                rough)
        }
        // A cooling rack is wires over the drop, not a solid road: the wires are drawn as wires
        // (`RaceSceneDressing.rackWires`), with the worktop showing through between them.
        if looks.contains(.rack) {
            root.addChild(RaceSceneDressing.rackWires(f, keep: { looks[$0] == .rack && !gaps[$0] }))
        }
        for look in Set(looks) where look != .grass && look != .rack {
            let material = RaceSceneKit.material(look, theme: theme, cup: cup)
            let uv = RaceSceneKit.uvScale(look)
            // The road itself.
            add(Race3DScene.strip(f.points, f.rights, from: -hw, to: hw, y: top, heights: heights,
                                  segments: { looks[$0] == look && !gaps[$0] }, uvScale: uv), material)
            // Verges out to the rails, where a side has a wall: the same stuff a clear warm shade darker, so the road
            // stands out from it at a glance.
            let verge = RaceSceneKit.material(look, theme: theme, cup: cup, shade: -0.24)
            for side in [-1.0, 1.0] {
                add(Race3DScene.strip(f.points, f.rights, from: side < 0 ? -wall : hw, to: side < 0 ? -hw : wall,
                                      y: top - 0.3, heights: heights,
                                      segments: { looks[$0] == look && plan.walled($0, side) },
                                      uvScale: uv), verge)
            }
            // A gap's water (or suds) lies down at the worktop, wide enough to read as a pool.
            add(Race3DScene.strip(f.points, f.rights, from: -wall, to: wall, y: 1.2, heights: nil,
                                  segments: { looks[$0] == look && gaps[$0] }, uvScale: uv), material)
        }
        // Foam heaped on a sink's suds: low clumps of bubbles drifting about the water, kept under the floating
        // platforms' tops (one or two draws for the whole sink).
        var foam = RaceBatch()
        var rng = TrackRandom(seed: 0x5_0D5)
        for i in 0..<n where gaps[i] && looks[i] == .suds {
            let j = (i + 1) % n
            for _ in 0..<2 {
                let t = rng.unit()
                let centre = f.points[i] + (f.points[j] - f.points[i]) * t
                let lateral = rng.double(-(wall - 12)...(wall - 12))
                let middle = centre + f.rights[i] * lateral
                for k in 0..<(3 + rng.int(0...4)) {
                    let r = Float(rng.double(3...8))
                    let offset = Vec2(rng.double(-14...14), rng.double(-14...14))
                    let at = Race3DScene.world(middle + offset, y: 1.3)
                    foam.add(k % 3 == 0 ? "foamLight" : "foam",
                             KitchenMaterial.glazedFood(k % 3 == 0 ? KitchenPalette.chalk
                                 : RaceSceneKit.colour(.suds, theme: theme).mixed(with: KitchenPalette.chalk, amount: 0.4))) { g in
                        g.sphere(radius: 1, segments: 10, rings: 5,
                                 place: RaceGeometry.Place(at: at, scale: [r, min(1, r * 0.3), r]))
                    }
                }
            }
        }
        if !foam.isEmpty { root.addChild(foam.entity(name: "foam")) }
        // Sheer sides: from the worktop up to the road where a side is open, up to the foot of the rail where it
        // has a wall (on raised stretches), in the edge colour of whatever the road is made of.
        let railOuter = wall + Double(RaceSceneDressing.railWidth)
        for look in Set(looks) {
            let side = RaceSceneKit.sideMaterial(look, theme: theme)
            for s in [-1.0, 1.0] {
                add(Race3DScene.wallMesh(f.points, f.rights, offset: s * hw, height: top, heights: heights, from: 0,
                                         only: { looks[$0] == look && plan.open($0, s) && thickness[$0] == nil }), side)
                // A held-up ledge (a pan handle, a bowl's rim) only shows its own edge.
                for depth in Set(thickness.compactMap { $0 }) {
                    add(Race3DScene.wallMesh(f.points, f.rights, offset: s * hw, height: top, heights: heights,
                                             depth: Float(depth),
                                             only: { looks[$0] == look && plan.open($0, s) && thickness[$0] == depth }),
                        side)
                }
                // The rounded rail (`RaceSceneDressing`) comes down to the road's own height; this side carries it
                // the rest of the way down to the worktop.
                add(Race3DScene.wallMesh(f.points, f.rights, offset: s * railOuter, height: 0, heights: heights,
                                         from: 0, only: { looks[$0] == look && plan.walled($0, s) && plan.raised($0) }),
                    side)
            }
        }
        // The finish along the edges: trims, lips, rounded rails and the contact shade at their feet.
        let ground: Float = cup == .cookout ? CookoutKit.deckY + 0.15 : -RaceKitchen.worktopDrop + 0.12
        root.addChild(RaceSceneDressing.edges(f, plan: plan, theme: theme, groundY: ground))
    }

    // MARK: Platforms

    private func buildRafts() {
        for raft in scene.rafts {
            let entity = art.platform(raft, kit: kit) ?? kit.plate(raft.platform)
            root.addChild(entity)
            rafts.append(RaftRig(raft: raft, entity: entity))
        }
    }

    // MARK: Hazards

    private func buildHazards() {
        for trap in scene.traps {
            let custom = art.hazard(trap, kit: kit)
            let object = custom ?? kit.utensil(for: trap)
            let base = kit.roadPoint(distance: trap.distance, lateral: trap.hazard.lateral)
            let holder = Entity()
            holder.position = base
            holder.orientation = Race3DScene.rotation(heading: trap.heading)
            holder.addChild(object)
            let shadow = kit.warningShadow(trap.hazard)
            holder.addChild(shadow)
            let glow = kit.warningGlow(trap.hazard)
            holder.addChild(glow)
            root.addChild(holder)
            Race3DScene.setEnabled(glow, false)
            hazards.append(HazardRig(trap: trap, object: object, shadow: shadow, glow: glow, glowSize: glow.scale,
                                     custom: custom != nil))
        }
    }

    // MARK: Every frame

    /// Moves everything on to race time `time` (`RaceSmoothClock`; 0 before the start), with `events` on.
    /// `displayTime` runs the throbs and flickers.
    func update(time: Double, displayTime: Double, events: RaceSceneMoment) {
        let step = time / Racing.dt
        let moment = RaceSceneMoment(on: events.on, step: Int(step.rounded(.down)), lap: events.lap)
        for rig in rafts {
            let spot = scene.platformSpot(rig.raft, step: step)
            let pose = scene.track.pose(atDistance: spot.distance, lateralOffset: spot.lateral)
            let y = Race3DScene.deckTop + Float(course.roadHeight(atDistance: spot.distance))
            rig.entity.position = Race3DScene.world(pose.position, y: y)
            rig.entity.orientation = Race3DScene.rotation(heading: pose.heading)
                * simd_quatf(angle: Float(sin(displayTime * 1.3 + spot.distance)) * 0.03, axis: [1, 0, 0])
        }
        for rig in hazards {
            let look = time > 0 ? scene.phase(rig.trap, step: step, events: moment)
                : (phase: RaceSceneCourse.Phase.idle, through: 0.0)
            if !rig.custom || !art.animate(rig.object, trap: rig.trap, phase: look.phase, through: look.through,
                                          time: displayTime) {
                RaceSceneKit.animateUtensil(rig.object, trap: rig.trap, phase: look.phase, through: look.through)
            }
            RaceSceneKit.animateWarning(shadow: rig.shadow, glow: rig.glow, glowSize: rig.glowSize, phase: look.phase,
                                        through: look.through, time: displayTime)
        }
        art.update(time: time, displayTime: displayTime, events: moment, kit: kit)
    }

    // MARK: Tongs

    /// Shows the tongs carrying kart `id` (drawn at `position`, facing `heading`) while it is being put back after
    /// a fall (`fall` steps left); call `endTongs()` after every kart has been drawn.
    func tongs(for id: PlayerID, at position: SIMD3<Float>, heading: Double, fall: Int) {
        guard fall > 0, fall <= RaceSceneRules.liftSteps else { return }
        let rig = tongRigs[id] ?? makeTongs(id)
        tongsSeen.insert(id)
        Race3DScene.setEnabled(rig.root, true)
        rig.root.position = position
        rig.root.orientation = Race3DScene.rotation(heading: heading)
        // Closed round the kart while carrying it down, opening in the last few steps to let go.
        let open = Float(max(0, 8 - fall)) / 8
        rig.left.orientation = simd_quatf(angle: 0.35 * open, axis: [1, 0, 0])
        rig.right.orientation = simd_quatf(angle: -0.35 * open, axis: [1, 0, 0])
    }

    /// Hides the tongs of every kart not drawn with them this frame.
    func endTongs() {
        for (id, rig) in tongRigs where !tongsSeen.contains(id) && rig.root.isEnabled {
            Race3DScene.setEnabled(rig.root, false)
        }
        tongsSeen.removeAll(keepingCapacity: true)
    }

    private func makeTongs(_ id: PlayerID) -> Tongs {
        let made = kit.tongs()
        root.addChild(made.root)
        let rig = Tongs(root: made.root, left: made.left, right: made.right)
        tongRigs[id] = rig
        return rig
    }
}

// MARK: - The kit

/// Shared pieces for scene art: materials for every road surface, where things go, and ready-made models (a
/// plate to drive on, a giant utensil, warning shadows and glows, the tongs). Scene art (`RaceSceneArt`) builds
/// its set dressing from these and from the kitchen kit (`KitchenMaterial`, `KitchenProps`).
@MainActor
final class RaceSceneKit {
    let course: RaceCourse
    let scene: RaceSceneCourse
    let theme: RaceTheme
    let frame: RaceTrackPieces.Frame
    /// Where scene art adds its pieces.
    let root: Entity

    init(course: RaceCourse, scene: RaceSceneCourse, theme: RaceTheme, frame: RaceTrackPieces.Frame, root: Entity) {
        self.course = course
        self.scene = scene
        self.theme = theme
        self.frame = frame
        self.root = root
    }

    // MARK: Where things go

    /// The world point on the road's top at centreline distance `distance`, `lateral` to the right, `up` above it.
    func roadPoint(distance: Double, lateral: Double, up: Float = 0) -> SIMD3<Float> {
        let p = scene.track.pose(atDistance: distance, lateralOffset: lateral).position
        return Race3DScene.world(p, y: Race3DScene.deckTop + Float(course.roadHeight(atDistance: distance)) + up)
    }

    /// The same at a lap fraction (as scenes are written).
    func roadPoint(at fraction: Double, lateral: Double, up: Float = 0) -> SIMD3<Float> {
        roadPoint(distance: (fraction - floor(fraction)) * scene.lapLength, lateral: lateral, up: up)
    }

    /// The direction of travel at a lap fraction, as an orientation.
    func roadTurn(at fraction: Double) -> simd_quatf {
        let d = (fraction - floor(fraction)) * scene.lapLength
        return Race3DScene.rotation(heading: scene.track.direction(atDistance: d).angle)
    }

    /// Adds `entity` at a lap fraction, `lateral` across the road, `up` above it, turned with the road.
    @discardableResult
    func place(_ entity: Entity, at fraction: Double, lateral: Double, up: Float = 0, turn: Float = 0) -> Entity {
        entity.position = roadPoint(at: fraction, lateral: lateral, up: up)
        entity.orientation = roadTurn(at: fraction) * simd_quatf(angle: turn, axis: [0, 1, 0])
        root.addChild(entity)
        return entity
    }

    // MARK: Materials

    /// The colour each road surface is drawn in.
    static func colour(_ look: RaceScene.Surface.Look, theme: RaceTheme) -> HexColor {
        switch look {
        case .deck: return RaceLook.safe(theme.road)
        case .wood: return KitchenPalette.woodLight
        case .board: return KitchenPalette.woodRaw
        case .steel, .foil: return KitchenPalette.steelBrushed
        case .ceramic: return KitchenPalette.ceramic
        case .cloth: return KitchenPalette.linen
        case .grate: return HexColor(0x2E2C2B)
        case .suds: return HexColor(0xE6F1F8)
        case .gravy: return HexColor(0x7A4A26)
        case .iceCream: return HexColor(0xF6C9D6)
        case .frost, .snow, .milk, .cereal: return RaceSurfacePatterns.base(look)
        case .flour, .dough, .icing, .sprinkles, .rack: return BakeSaleSurfaces.base(look)
        case .grass: return HexColor(0x6FA84A)
        case .paper: return HexColor(0xC9A57A)
        case .plastic: return HexColor(0x4F9AD6)
        }
    }

    /// The material for road surface `look` (`shade` below 0 darkens it warmly, for the verges): the generated
    /// surfaces with depth (`RaceSceneSurfaces`), the fondant deck from the classic track. Cloth is gingham in the
    /// cup's check (blue indoors, red at the cookout).
    static func material(_ look: RaceScene.Surface.Look, theme: RaceTheme, cup: RaceScene.Cup = .dinner,
                         shade: Double = 0) -> any RealityKit.Material {
        let base = colour(look, theme: theme)
        let check = cup == .cookout ? KitchenPalette.ginghamRed : KitchenPalette.ginghamCheck
        if let surface = RaceSceneSurfaces.material(look, base: base, check: check, shade: shade) {
            return surface
        }
        if shade == 0 { return RaceKitchen.trackMaterial(theme) }
        return KitchenMaterial.matteFood(base.mixed(with: KitchenPalette.contact, amount: -shade))
    }

    /// The texture scale for road surface `look` (world units to texture coordinates).
    static func uvScale(_ look: RaceScene.Surface.Look) -> Float {
        look == .deck ? 1 / 160 : 1 / RaceSceneSurfaces.tile
    }

    /// The material for the sheer side of a stretch made of `look`.
    static func sideMaterial(_ look: RaceScene.Surface.Look, theme: RaceTheme) -> any RealityKit.Material {
        let c = colour(look, theme: theme).mixed(with: HexColor(0x000000), amount: 0.28)
        return RaceLook.doubleSided(c, glossy: look == .ceramic || look == .steel || look == .plastic)
    }

    // MARK: Ready-made pieces

    /// Unit meshes, stretched to size by `part`.
    let box = MeshResource.generateBox(size: 1)
    let roundBox = MeshResource.generateBox(size: 1, cornerRadius: 0.2)
    let cylinder = MeshResource.generateCylinder(height: 1, radius: 1)
    let sphere = MeshResource.generateSphere(radius: 1)

    /// A unit mesh stretched to `size` at `position` in `parent`.
    @discardableResult
    func part(_ mesh: MeshResource, _ material: any RealityKit.Material, size: SIMD3<Float>,
              at position: SIMD3<Float>, in parent: Entity, turn: simd_quatf? = nil) -> ModelEntity {
        let e = ModelEntity(mesh: mesh, materials: [material])
        e.scale = size
        e.position = position
        if let turn { e.orientation = turn }
        parent.addChild(e)
        return e
    }

    /// A plate to drive on (a platform's shared look): its top at the entity's origin.
    func plate(_ p: RaceScene.Platform) -> Entity {
        let e = Entity()
        let l = Float(p.halfLength), w = Float(p.halfWidth)
        part(cylinder, KitchenMaterial.ceramic(), size: [l, 4, w], at: [0, -2, 0], in: e)
        part(cylinder, KitchenMaterial.ceramic(tint: KitchenPalette.glazes[1]), size: [l * 1.06, 2.5, w * 1.06],
             at: [0, -4.5, 0], in: e)
        return e
    }

    /// The shared hazard look, by what it does: a giant fork that stabs down (spin), a spatula that sweeps in
    /// (knock), a ladle that scoops up (toss) or a gravy boat that pours (slow). Hangs above the road until it acts
    /// (`animateUtensil`).
    func utensil(for trap: RaceSceneCourse.Trap) -> Entity {
        let e = Entity()
        let steel = KitchenMaterial.steelBrushed
        let handle = KitchenMaterial.wood(.dark)
        let w = Float(trap.hazard.halfWidth), l = Float(trap.hazard.halfLength)
        switch trap.hazard.effect {
        case .spin:
            // Four prongs and a neck, coming straight down.
            for k in 0..<4 {
                let x = (Float(k) - 1.5) * w * 0.4
                part(box, steel, size: [4, 46, 4], at: [0, 23, x], in: e)
            }
            part(roundBox, steel, size: [8, 14, w * 1.5], at: [0, 50, 0], in: e)
            part(cylinder, handle, size: [5, 160, 5], at: [0, 135, 0], in: e)
        case .knock:
            // A spatula's blade flat to the road, its handle reaching up and out.
            part(roundBox, steel, size: [l * 2, 3, w * 2], at: [0, 2, 0], in: e)
            part(cylinder, handle, size: [5, 150, 5], at: [0, 80, -w - 40], in: e,
                 turn: simd_quatf(angle: 0.5, axis: [1, 0, 0]))
        case .toss:
            part(cylinder, steel, size: [w, 8, w], at: [0, 4, 0], in: e)
            part(cylinder, steel, size: [4, 150, 4], at: [0, 80, 0], in: e)
        case .slow:
            part(roundBox, KitchenMaterial.ceramic(), size: [l * 1.2, 26, w], at: [0, 13, 0], in: e)
            part(cylinder, KitchenMaterial.glazedFood(HexColor(0x7A4A26)), size: [w * 0.9, 1.5, w * 0.9],
                 at: [0, 0.8, 0], in: e)
        }
        KitchenProps.castsShadows(e, false)
        return e
    }

    /// Moves a shared utensil through its cycle: high and out of the way when idle, lowering slowly as it warns
    /// (shaking in the last third), down on the road while it acts, back up after.
    static func animateUtensil(_ e: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                               through: Double) {
        let high: Float = 150, ready: Float = 70
        var y: Float = high
        var x: Float = 0
        switch phase {
        case .idle:
            y = high
        case .warning:
            let t = Float(through)
            y = high + (ready - high) * t * t * (3 - 2 * t)
            if t > 0.66 { x = sin(t * 90) * 2.5 }
        case .acting:
            let t = Float(through)
            // Slam down in the first fifth, hold, then lift away in the last fifth.
            y = t < 0.2 ? ready * (1 - t / 0.2) : (t > 0.8 ? ready * (t - 0.8) / 0.2 : 0)
        }
        if case .knock(_) = trap.hazard.effect, phase == .acting {
            // The spatula sweeps across as it comes down.
            let t = Float(through)
            x = 0
            e.position = [0, y, (t - 0.5) * Float(trap.hazard.halfWidth) * 0.8]
            return
        }
        e.position = [x, y, 0]
    }

    /// A dark shadow on the road under a hazard: it spreads and darkens as the hazard comes down.
    func warningShadow(_ h: RaceScene.Hazard) -> Entity {
        let e = ModelEntity(mesh: .generatePlane(width: 2, depth: 2), materials: [KitchenMaterial.contactShadow(strength: 0.75)])
        e.position = [0, 0.4, 0]
        e.scale = [Float(h.halfLength), 1, Float(h.halfWidth)]
        e.components.set(OpacityComponent(opacity: 0))
        return e
    }

    /// A warm glow ring round a hazard that throbs faster as it gets close to acting.
    func warningGlow(_ h: RaceScene.Hazard) -> Entity {
        let ring = KitchenMeshes.ring(radius: 1, width: 0.14) ?? MeshResource.generatePlane(width: 2, depth: 2)
        let e = ModelEntity(mesh: ring, materials: [KitchenMaterial.unlit(HexColor(0xFF7A3D), opacity: 0.85)])
        e.position = [0, 0.6, 0]
        e.scale = [Float(h.halfLength) * 1.15, 1, Float(h.halfWidth) * 1.15]
        return e
    }

    /// The warning's look at a moment: the shadow grows from nothing to dark over the warning and stays while it
    /// acts; the glow throbs faster and faster through the warning.
    static func animateWarning(shadow: Entity, glow: Entity, glowSize: SIMD3<Float>, phase: RaceSceneCourse.Phase,
                               through: Double, time: Double) {
        var opacity: Float = 0
        var glowOn = false
        switch phase {
        case .idle:
            opacity = 0
        case .warning:
            opacity = 0.25 + 0.65 * Float(through)
            glowOn = true
            let throb = 0.9 + 0.1 * Float(sin(time * (8 + 22 * through)))
            let s = 0.85 + 0.25 * Float(through)
            glow.scale = glowSize * (throb * s)
        case .acting:
            opacity = 0.9
        }
        let current = shadow.components[OpacityComponent.self]?.opacity ?? 0
        if abs(current - opacity) > 0.02 { shadow.components.set(OpacityComponent(opacity: opacity)) }
        if glow.isEnabled != glowOn { Race3DScene.setEnabled(glow, glowOn) }
    }


    /// Giant kitchen tongs: two steel arms meeting at a hinge high above, their tips at the origin either side of a
    /// kart.
    func tongs() -> (root: Entity, left: Entity, right: Entity) {
        let root = Entity()
        let steel = KitchenMaterial.steelBrushed
        let grip = KitchenMaterial.toyPaint(HexColor(0xD8402E))
        func arm(_ side: Float) -> Entity {
            let pivot = Entity()
            pivot.position = [0, 120, 0]
            let a = Entity()
            pivot.addChild(a)
            // The long arm down to the tip, a scalloped pad at the tip and a red grip up top.
            // The tips close on a kart's sides (it draws about 14 wide over the wheels, `KartModel.displayScale`).
            part(box, steel, size: [6, 120, 3], at: [0, -60, side * 9], in: a)
            part(roundBox, steel, size: [16, 10, 3], at: [0, -118, side * 9], in: a)
            part(roundBox, grip, size: [8, 40, 3], at: [0, 30, side * 9], in: a)
            root.addChild(pivot)
            return pivot
        }
        let left = arm(-1), right = arm(1)
        KitchenProps.castsShadows(root, false)
        Race3DScene.setEnabled(root, false)
        return (root, left, right)
    }
}

// MARK: - Scene art

/// One scene's own art: its set dressing, and optionally its own models and motion for its hazards and platforms.
/// Subclass it in the cup's art file (`DinnerCupArt`, `CookoutCupArt`) and list the subclass there under the
/// scene's `art` key. Everything here has a plain default, so a scene with no art yet still races.
@MainActor
class RaceSceneArt {
    required init() {}

    /// Adds the scene's set dressing to `kit.root` (the road, rails, sides, platforms and hazards are there
    /// already). Called once, as one stage of the world's build.
    func build(in kit: RaceSceneKit) {}

    /// The model for a hazard (its origin on the road under the hazard's middle, +x along the road), or nil for the
    /// shared look (`RaceSceneKit.utensil`).
    func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? { nil }

    /// Moves a hazard model this art made through its cycle; return false to use the shared motion instead.
    func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase, through: Double,
                 time: Double) -> Bool { false }

    /// The model for a platform (its top at the origin), or nil for a plate.
    func platform(_ raft: RaceSceneCourse.Raft, kit: RaceSceneKit) -> Entity? { nil }

    /// Every frame: race time `time` (0 before the start), the display clock and which events are on.
    func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {}

    /// The art for scene `key` (plain art when no cup lists it).
    static func make(_ key: String) -> RaceSceneArt {
        let type = DinnerCupArt.arts[key] ?? CookoutCupArt.arts[key]
            ?? MidnightSnackCupArt.arts[key]
            ?? BakeSaleCupArt.arts[key]
            ?? RaceSceneArt.self
        return type.init()
    }
}

#endif
