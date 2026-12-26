#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The arena as a 3D scene: a big seasoned cast-iron frying pan on a steel hob, set into a stone worktop with a
/// few kitchen things round it, seen by a tabletop camera that
/// keeps the toys in play in the picture (`BumperStage.shot`). The players are little wind-up
/// toys (deep bumper skirt, a lacquered tub in their colour with the player's own character riding in it,
/// `BumperRider`, a winding key that turns as they roll) with soft contact shadows. Heat shows as a terracotta-to-butter glow round the shrinking
/// safe surface, with a dashed chalk line where the edge goes next.
///
/// Drawn from `BumperFrame`s on RealityKit's own update event (others interpolated, my toy predicted), so toys move
/// at the display rate, not the 30 Hz step rate, and nothing in SwiftUI is invalidated per frame. Everything is
/// built once; the bump rings and knock-out puffs come from fixed pools sized by the graphics tier.
struct BumperWorld3DView: View {
    let client: BumperClient
    let clock: SystemClock
    let me: PlayerID
    let players: [PlayerInfo]
    /// `Bumper3DScene.init` is trivial: this default is re-evaluated on every parent update; the real set-up
    /// happens once, in the make closure.
    @State private var scene = Bumper3DScene()

    var body: some View {
        let scene = self.scene, client = self.client, clock = self.clock
        let players = self.players
        RealityView { [scene] content in
            content.camera = .virtual
            // Every rider built ahead (meshes off the main thread), so a toy's first frame only clones.
            await TinyPersonLook.prewarm(BumperRider.requests(players))
            scene.setUp()
            content.add(scene.root)
            // Weak: the scene owns the subscription. Driven by RealityKit's own render loop.
            scene.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak scene] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated {
                    guard let scene else { return }
                    let now = client.renderTime(wall: clock.now(), frameDelta: delta)
                    scene.update(frame: client.frame(at: now), delta: delta)
                }
            }
        } update: { _ in
            scene.me = me
            scene.players = players
        }
        // The view's shape sets how far the camera zooms out (`BumperStage.zoomOut`): on an iPad's squarer screen
        // the pan keeps its side rails for the thumbs. Never on a phone.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            scene.viewSize = size
        }
        .background(BumperColors.backdrop)
    }
}

/// Owns the RealityKit entities and moves them every rendered frame.
@MainActor
final class Bumper3DScene {
    /// Layers just above the safe surface (scene units), far enough apart that they never flicker.
    /// The hot edge band sits just under the safe surface's top, so only its outer half (outside the surface)
    /// shows.
    static let edgeGlowY: Float = Float(BumperStage.surfaceHeight) - 0.7
    static let puddleY: Float = Float(BumperStage.surfaceHeight) + 0.3
    static let warningY: Float = Float(BumperStage.surfaceHeight) + 0.5
    static let trailY: Float = Float(BumperStage.surfaceHeight) + 0.7
    static let shadowY: Float = Float(BumperStage.surfaceHeight) + 1.1
    static let ringY: Float = Float(BumperStage.surfaceHeight) + 1.4
    /// The worktop's height (the hob's plate stands 8 above it).
    static let worktopY: Float = Float(BumperStage.hobTop) - 8
    /// Dashes in the "edge goes here next" line.
    static let dashCount = 40
    /// The pointer floating over my toy: its tip (9 under its middle) clear of the rider's head, which tops out
    /// at 50 x 1.18 = 59 over the surface (`BumperStage.toyHeight`, `toyDrawScale`).
    static let pointerHeight: Float = 68
    /// The drawn toy's scale over its collision size.
    static let drawScale = Float(BumperStage.toyDrawScale)
    /// The effect timer's bars, over the surface (in the toy's root, which stands on it), above the shadow layers.
    static let timerY: Float = 1.6

    /// One draw order for the see-through layers lying on the surface (the butter, dash streaks, contact shadows,
    /// bump rings): RealityKit sorts see-through meshes by distance, so without it a toy's shadow and the butter
    /// under it swap order as the toy moves and the butter seems to cut through the toy's shadow and base.
    private static let floorLayers = ModelSortGroup(depthPass: nil)
    static func floorLayer(_ entity: Entity, order: Int32) {
        entity.components.set(ModelSortGroupComponent(group: floorLayers, order: order))
    }
    enum FloorOrder {
        static let butter: Int32 = 0
        static let trail: Int32 = 1
        static let shadow: Int32 = 2
        static let ring: Int32 = 3
    }

    private(set) lazy var root = Entity()
    var me: PlayerID? {
        didSet { if me != oldValue { resetToys() } }
    }
    var players: [PlayerInfo] = [] {
        didSet { if players != oldValue { resetToys() } }
    }
    var subscription: EventSubscription?
    /// The RealityView's size in points (zero until laid out): the camera's field of view follows its shape.
    var viewSize: CGSize = .zero {
        didSet { if viewSize != oldValue { applyFieldOfView() } }
    }

    private lazy var camera = PerspectiveCamera()
    private var isSetUp = false
    private var profile = GraphicsProfile(tier: .standard)
    private var reduceMotion = false
    private var time: Double = 0
    private var frameIndex = 0

    // Lazy, like `camera`, so a throwaway scene allocates no entities.
    private lazy var surface = Entity()
    private var surfaceRadius: Double = -1
    /// The hot band round the safe surface's edge, scaled with it.
    private lazy var edgeGlow = Entity()
    /// The hot metal outside the safe surface (`BumperLook.pan`).
    private var heat: Entity?
    /// What the camera frames now, easing toward the toys in play (`BumperStage.shot`).
    private var follow = BumperStage.ShotFollow()
    /// Which side of the round-over card its winner is shown on, while it is up.
    private var winnerSide: Double?
    private var cameraRoll: Float = 0
    private lazy var butter = Entity()
    private var butterAt: Vec2?
    private lazy var warning = Entity()
    private var dashes: [Entity] = []
    private var warningRadius: Double = -1
    private lazy var ironPickup = Entity()
    private lazy var jellyPickup = Entity()
    private lazy var pickupShadow = Entity()
    private var pickupShown: (kind: Bumper.PickupKind, at: Double)?

    private var toys: [PlayerID: ToyRig] = [:]
    private var rings: [Effect] = []
    private var puffs: [Effect] = []
    private var shake: (started: Double, amplitude: Float)?
    private var seed: UInt32 = 0x9E37_79B9

    /// One pooled effect (a bump ring or a steam puff).
    private struct Effect {
        let entity: ModelEntity
        var position: SIMD3<Float> = .zero
        var velocity: SIMD3<Float> = .zero
        var age: Double = 0
        var life: Double = 0
        /// How far a bump ring widens.
        var reach: Double = 0
        var alive = false
    }

    /// One player's toy and its decorations.
    @MainActor
    private final class ToyRig {
        /// World position (on the safe surface).
        let root = Entity()
        /// Tilt, squash and hop.
        let body = Entity()
        let heading: Entity
        let key: Entity
        let ironBand: Entity
        let jellyRing: Entity
        /// The effect timer's bars, in order round the toy (`BumperStage.effectRingBars`).
        let timerBars: [Entity]
        var timerShown = 0
        var timerKind: Bumper.PickupKind?
        /// Under the scene root, so it stays on the surface while the toy hops.
        let shadow: Entity
        /// Dash streak discs, under the scene root.
        let trails: [Entity]
        /// The pointer over my toy, or the name sign over someone else's.
        let marker: Entity?
        let isMine: Bool
        /// The name sign's width (scene units) and how strongly it shows (`updateTags`).
        var tagWidth = 0.0
        var tagOpacity: Float = 1
        var tagHiding = false
        var shownHeading: Double = 0
        var keyAngle: Float = 0
        var lastPosition: Vec2?
        /// The last hit it showed (`BumperFrame.Hit.serial`).
        var hitSerial = 0
        var wasActive = true
        var squashStarted: Double?
        var squashStrength = 1.0
        var dropStarted: Double?
        var shadowHeight: Float = -1
        var seen = 0

        init(heading: Entity, key: Entity, ironBand: Entity, jellyRing: Entity, timerBars: [Entity], shadow: Entity,
             trails: [Entity], marker: Entity?, isMine: Bool) {
            self.heading = heading
            self.key = key
            self.ironBand = ironBand
            self.jellyRing = jellyRing
            self.timerBars = timerBars
            self.shadow = shadow
            self.trails = trails
            self.marker = marker
            self.isMine = isMine
        }
    }

    init() {}

    deinit {
        subscription?.cancel()
    }

    // MARK: Set-up

    func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        profile = GraphicsSettings.profile
        camera.camera.near = 5
        camera.camera.far = 6000
        camera.camera.fieldOfViewOrientation = .vertical
        applyFieldOfView()
        root.addChild(camera)
        placeCamera(roll: 0)

        // Lights first: the rig tunes ceramic roughness for materials built after it. The key comes from the
        // camera's left at 45 degrees, so the soft shadows fall right and away from the viewer.
        KitchenLighting.install(on: root, unit: 1, focus: .zero, span: 900 * BumperLook.span, cameraYaw: 0)

        root.addChild(BumperLook.worktop(y: Self.worktopY))
        root.addChild(BumperLook.hob())
        let warmth = KitchenAtmosphere.lightPool(width: 940 * BumperLook.span, depth: 900 * BumperLook.span,
                                                 strength: 0.2,
                                                 colour: BumperColors.heatMiddle)
        warmth.position = [0, Float(BumperStage.hobTop) + 0.2, -10]
        root.addChild(warmth)
        let panShadow = KitchenProps.contactShadow(radius: 420 * BumperLook.span, opacity: 0.3)
        panShadow.position = [0, Float(BumperStage.hobTop) + 0.4, 6]
        root.addChild(panShadow)
        root.addChild(BumperLook.props(y: Self.worktopY))

        let built = BumperLook.pan()
        surface = built.surface
        heat = built.pan.findEntity(named: "heat")
        heat?.isEnabled = false
        root.addChild(built.pan)
        edgeGlow = BumperLook.edgeGlow()
        edgeGlow.position.y = Self.edgeGlowY
        edgeGlow.isEnabled = false
        root.addChild(edgeGlow)

        // The butter puddle, moved to each round's patch.
        let side = Float(Bumper.butterRadius) * 2.5
        let puddle = KitchenProps.model(BumperLook.mesh("butter") { .generatePlane(width: side, depth: side) },
                                        BumperLook.butterPuddle(), name: "butter")
        puddle.components.set(DynamicLightShadowComponent(castsShadow: false))
        Self.floorLayer(puddle, order: FloorOrder.butter)
        butter.addChild(puddle)
        butter.orientation = simd_quatf(angle: 0.6, axis: [0, 1, 0])
        butter.isEnabled = false
        root.addChild(butter)

        makeWarning()

        ironPickup = BumperLook.ironPickup()
        jellyPickup = BumperLook.jellyPickup()
        for pickup in [ironPickup, jellyPickup] {
            KitchenProps.castsShadows(pickup, profile.castsKeyShadows)
            pickup.isEnabled = false
            root.addChild(pickup)
        }
        pickupShadow = KitchenProps.contactShadow(radius: 22)
        Self.floorLayer(pickupShadow, order: FloorOrder.shadow)
        pickupShadow.isEnabled = false
        root.addChild(pickupShadow)

        makePools()
    }

    /// The dashed chalk line where the edge will be in about a second and a half: short dashes laid round a
    /// circle, moved (never rebuilt) as the radius changes.
    private func makeWarning() {
        let mesh = BumperLook.mesh("dash") { .generateBox(width: 10, height: 0.4, depth: 2.6, cornerRadius: 0.2) }
        let chalk = KitchenMaterial.chalk(opacity: 0.8)
        for k in 0..<Self.dashCount {
            let a = Float(k) / Float(Self.dashCount) * 2 * .pi
            let dash = KitchenProps.model(mesh, chalk, name: "dash")
            dash.orientation = simd_quatf(angle: -a - .pi / 2, axis: [0, 1, 0])   // along the circle
            dash.components.set(DynamicLightShadowComponent(castsShadow: false))
            warning.addChild(dash)
            dashes.append(dash)
        }
        warning.isEnabled = false
        root.addChild(warning)
    }

    /// The bump rings and knock-out puffs, sized by the graphics tier.
    private func makePools() {
        if let ringMesh = BumperLook.mesh("bump-ring", { KitchenMeshes.ring(radius: 1, width: 0.14, segments: 40) }) {
            let chalk = KitchenMaterial.chalk(opacity: 0.9)
            for _ in 0..<profile.particles(6) {
                let e = ModelEntity(mesh: ringMesh, materials: [chalk])
                e.components.set(DynamicLightShadowComponent(castsShadow: false))
                Self.floorLayer(e, order: FloorOrder.ring)
                e.isEnabled = false
                root.addChild(e)
                rings.append(Effect(entity: e))
            }
        }
        if let puffMesh = BumperLook.mesh("puff", { .generateSphere(radius: 6) }) {
            let steam = KitchenMaterial.unlit(KitchenPalette.chalk, opacity: 0.75)
            for _ in 0..<profile.particles(20) {
                let e = ModelEntity(mesh: puffMesh, materials: [steam])
                e.components.set(DynamicLightShadowComponent(castsShadow: false))
                e.isEnabled = false
                root.addChild(e)
                puffs.append(Effect(entity: e))
            }
        }
    }

    // MARK: Toys

    /// The rig for `id`, built the first time it is seen (once per player per match, never per frame).
    private func toy(for id: PlayerID, heading: Double) -> ToyRig? {
        if let rig = toys[id] { return rig }
        guard isSetUp, let player = players.first(where: { $0.id == id }) else { return nil }
        let parts = BumperLook.toy(colorIndex: player.colorIndex)
        KitchenProps.castsShadows(parts.heading, profile.castsKeyShadows)
        let isMine = id == me

        var marker: Entity?
        if isMine {
            let pointer = ModelEntity(mesh: .generateCone(height: 18, radius: 10),
                                      materials: [KitchenMaterial.unlit(PlayerTint(index: player.colorIndex).hex)])
            pointer.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])   // point down
            pointer.position = [0, Self.pointerHeight, 0]
            pointer.components.set(DynamicLightShadowComponent(castsShadow: false))
            marker = pointer
        } else if let badge = BumperLook.nameTag(for: player, height: Float(BumperStage.badgeSize)) {
            badge.position = [0, Float(BumperStage.badgeHeight), 0]
            marker = badge
        }

        let shadow = KitchenProps.contactShadow(radius: Float(Bumper.puckRadius) * 1.45 * Self.drawScale)
        Self.floorLayer(shadow, order: FloorOrder.shadow)
        root.addChild(shadow)
        var trails: [Entity] = []
        let bright = PlayerTint(index: player.colorIndex).hex
        for k in 0..<profile.particles(3) {
            let radius = Float(Bumper.puckRadius) * Self.drawScale * (1 - 0.15 * Float(k + 1))
            let disc = KitchenProps.model(BumperLook.mesh("trail-\(k)") { .generateCylinder(height: 0.3, radius: radius) },
                                          KitchenMaterial.unlit(bright, opacity: 0.3 - 0.07 * Float(k)), name: "trail")
            disc.components.set(DynamicLightShadowComponent(castsShadow: false))
            Self.floorLayer(disc, order: FloorOrder.trail)
            disc.isEnabled = false
            root.addChild(disc)
            trails.append(disc)
        }

        // The effect timer: short opaque bars lying round the toy, clockwise from the far side (12 o'clock as seen
        // from the camera); the last ones go out first as the effect runs down.
        let timer = Entity()
        timer.name = "effectTimer"
        timer.position = [0, Self.timerY, 0]
        var timerBars: [Entity] = []
        let n = BumperStage.effectRingSegments
        let ringR = Float(BumperStage.effectRingRadius)
        let barLength = 2 * .pi * ringR / Float(n) * 0.62
        let barMesh = BumperLook.mesh("timer-bar") { .generateBox(width: barLength, height: 0.8, depth: 3.2, cornerRadius: 0.4) }
        for k in 0..<n {
            let a = -Float.pi / 2 + 2 * .pi * (Float(k) + 0.5) / Float(n)
            let bar = KitchenProps.model(barMesh, KitchenMaterial.unlit(BumperColors.timerIron), name: "timerBar")
            bar.position = [ringR * cos(a), 0, ringR * sin(a)]
            bar.orientation = simd_quatf(angle: -a - .pi / 2, axis: [0, 1, 0])   // along the circle
            bar.components.set(DynamicLightShadowComponent(castsShadow: false))
            bar.isEnabled = false
            timer.addChild(bar)
            timerBars.append(bar)
        }

        let rig = ToyRig(heading: parts.heading, key: parts.key, ironBand: parts.ironBand, jellyRing: parts.jellyRing,
                         timerBars: timerBars, shadow: shadow, trails: trails, marker: marker, isMine: isMine)
        if !isMine, let marker { rig.tagWidth = Double(marker.visualBounds(relativeTo: nil).extents.x) }
        rig.root.addChild(timer)
        // The player's character riding in the tub, turning with the toy.
        parts.heading.addChild(BumperRider.make(player, castsShadows: profile.castsKeyShadows))
        rig.body.addChild(parts.heading)
        rig.root.addChild(rig.body)
        if let marker { rig.root.addChild(marker) }
        root.addChild(rig.root)
        rig.shownHeading = heading
        // Set down from above when the match opens (a new round's line-up does the same, below).
        if !reduceMotion { rig.dropStarted = time }
        toys[id] = rig
        return rig
    }

    /// Forgets every toy (a player left or changed): they are rebuilt from the next frame.
    private func resetToys() {
        for rig in toys.values {
            rig.root.removeFromParent()
            rig.shadow.removeFromParent()
            for t in rig.trails { t.removeFromParent() }
        }
        toys.removeAll()
    }

    // MARK: Per frame

    func update(frame: BumperFrame?, delta: Double) {
        guard isSetUp, let frame else { return }
        let dt = min(max(delta, 0), 0.05)
        time += dt
        frameIndex &+= 1
        reduceMotion = UIAccessibility.isReduceMotionEnabled
        let view = frame.view

        updateSurface(view)
        updateFraming(view, dt: dt)
        updateButter(view.butter)
        updatePickup(view.pickup)
        for puck in view.pucks {
            guard let rig = toy(for: puck.id, heading: puck.heading) else { continue }
            rig.seen = frameIndex
            updateToy(rig, puck, frame: frame, dt: dt)
        }
        for rig in toys.values where rig.seen != frameIndex { hide(rig) }
        updateTags(view, dt: dt)
        Self.updateEffects(&rings, dt: dt, ring: true)
        Self.updateEffects(&puffs, dt: dt, ring: false)
        updateShake()
    }

    /// The safe surface's size and the dashed line where its edge goes next.
    private func updateSurface(_ view: Bumper.PublicView) {
        let r = max(view.radius, 1)
        if abs(r - surfaceRadius) > 0.05 {
            surfaceRadius = r
            let s = Float(r / Bumper.panRadius)
            surface.scale = [s, 1, s]
            edgeGlow.scale = [Float(r), 1, Float(r)]
        }
        // The hot band shows once the heat has started eating the pan.
        // Before that nothing red shows: the cold surface's edge is a fraction short of the round glow under it.
        let hot = r < Bumper.panRadius - 0.2
        Self.setEnabled(edgeGlow, hot)
        if let heat { Self.setEnabled(heat, hot) }
        var soon: Double?
        if let fightSteps = view.fightStep {
            let next = BumperPhysics.radius(atFightStep: fightSteps + 45)
            if next < r - 0.5 { soon = next }
        }
        Self.setEnabled(warning, soon != nil)
        if let soon, abs(soon - warningRadius) > 0.2 {
            warningRadius = soon
            for (k, dash) in dashes.enumerated() {
                let a = Double(k) / Double(Self.dashCount) * 2 * .pi
                dash.position = [Float(soon * cos(a)), Self.warningY, Float(soon * sin(a))]
            }
        }
    }

    private func updateButter(_ at: Vec2) {
        guard at != butterAt else { return }
        butterAt = at
        butter.position = Self.world(at, y: Self.puddleY)
        Self.setEnabled(butter, true)
    }

    /// The pickup bobs and turns slowly over its soft shadow, and pops in when it appears.
    private func updatePickup(_ pickup: Bumper.PickupView?) {
        guard let pickup else {
            pickupShown = nil
            Self.setEnabled(ironPickup, false)
            Self.setEnabled(jellyPickup, false)
            Self.setEnabled(pickupShadow, false)
            return
        }
        if pickupShown?.kind != pickup.kind { pickupShown = (pickup.kind, time) }
        let node = pickup.kind == .iron ? ironPickup : jellyPickup
        Self.setEnabled(pickup.kind == .iron ? jellyPickup : ironPickup, false)
        Self.setEnabled(node, true)
        Self.setEnabled(pickupShadow, true)
        let bob = reduceMotion ? 0 : 3 * sin(time * 4)
        let lift = 5 + bob
        node.position = Self.world(pickup.position, y: Float(BumperStage.surfaceHeight + lift))
        if !reduceMotion { node.orientation = simd_quatf(angle: Float(time * 1.2), axis: [0, 1, 0]) }
        let age = time - (pickupShown?.at ?? time)
        let e = Float(min(max(age / 0.25, 0), 1))
        let pop = reduceMotion ? 1 : e * (1 + 0.25 * (1 - e) * 4 * e)
        node.scale = SIMD3<Float>(repeating: max(pop, 0.01))
        pickupShadow.position = Self.world(pickup.position, y: Self.shadowY)
        KitchenProps.settleContactShadow(pickupShadow, height: Float(lift), unit: 1)
    }

    /// Places, turns, tips and squashes one toy, and fires its bump, knock-out and landing moments.
    private func updateToy(_ rig: ToyRig, _ puck: Bumper.PuckView, frame: BumperFrame, dt: Double) {
        let latest = frame.latest
        let p = puck.position
        // A new round's line-up moved it a long way: set it down from above.
        if let last = rig.lastPosition, last.distance(to: p) > BumperInterpolation.teleportDistance, puck.isActive,
           !reduceMotion {
            rig.dropStarted = time
        }
        rig.lastPosition = p
        if puck.status == .out {
            hide(rig)
            rig.wasActive = false
            return
        }
        Self.setEnabled(rig.root, true)

        // The knock-out moment: a puff of steam where it left the safe surface and a small nudge of the camera.
        if puck.status == .falling && rig.wasActive {
            knockOut(at: p, aboutMe: rig.isMine)
        }
        rig.wasActive = puck.isActive
        // A hard bump: squash, a chalk ring, and a nudge when it is mine.
        let hit = frame.hits[puck.id]
        if let hit, hit.serial != rig.hitSerial, puck.isActive {
            let strength = BumperStage.hitStrength(speed: hit.speed)
            if !reduceMotion {
                rig.squashStarted = time
                rig.squashStrength = strength
            }
            spawnRing(at: p, strength: strength)
            if rig.isMine { startShake(degrees: 0.3 * Float(strength)) }
        }
        rig.hitSerial = hit?.serial ?? rig.hitSerial

        var position = p
        var height = 0.0, tilt = 0.0, scale = 1.0
        var lean = Vec2(1, 0)
        let speed = puck.velocity.length
        if puck.status == .falling {
            let r = p.length
            let hop = BumperStage.fallHop(progress: puck.fall ?? 0, radius: r)
            let out = r > 1e-6 ? p / r : Vec2(1, 0)
            position = p + out * hop.outward
            height = hop.height
            tilt = hop.tilt
            lean = out
            scale = hop.scale
        } else {
            if let started = rig.dropStarted {
                let age = time - started
                if age < BumperStage.dropDuration {
                    height = BumperStage.dropIn(age: age)
                } else {
                    rig.dropStarted = nil
                    if !reduceMotion {
                        rig.squashStarted = time
                        rig.squashStrength = 1
                    }
                }
            }
            if puck.isDashing, speed > 1 {
                tilt = 0.16   // leaning into the burst
                lean = puck.velocity / speed
                height += BumperStage.tiltLift(tilt)   // on the low edge of its skirt, not through the surface
            }
            if latest.phase == .roundOver, latest.roundWinner == puck.id, !reduceMotion {
                height += abs(sin(time * 7)) * 9   // the round's winner hops on the spot
            }
        }

        // Turn smoothly toward the heading (my stick turns it at once, the host's 30 Hz heading in steps).
        rig.shownHeading = AngleMath.lerpAngle(rig.shownHeading, puck.heading, 1 - exp(-18 * dt))
        rig.heading.orientation = simd_quatf(angle: Float(-rig.shownHeading), axis: [0, 1, 0])
        // The winding key turns, faster the faster it rolls.
        rig.keyAngle += Float(dt * (1.6 + min(speed, 600) / 50))
        if rig.keyAngle > 2 * .pi { rig.keyAngle -= 2 * .pi }
        rig.key.orientation = simd_quatf(angle: rig.keyAngle, axis: [1, 0, 0])
        Self.setEnabled(rig.ironBand, puck.effect == .iron)
        Self.setEnabled(rig.jellyRing, puck.effect == .jelly)
        updateTimer(rig, puck)

        var sx = 1.0, sy = 1.0
        if let started = rig.squashStarted {
            let age = time - started
            if age < BumperStage.squashDuration {
                let squash = BumperStage.squash(age: age, strength: rig.squashStrength)
                sx = squash.horizontal
                sy = squash.vertical
            } else {
                rig.squashStarted = nil
            }
        }
        if puck.effect == .jelly, !reduceMotion {
            let w = 0.045 * sin(time * 15)
            sy *= 1 + w
            sx *= 1 - w * 0.5
        }
        if puck.effect == .iron {
            sy *= 0.94   // heavy: it sits lower and wider
            sx *= 1.03
        }

        rig.root.position = Self.world(position, y: Float(BumperStage.surfaceHeight + height))
        rig.body.orientation = simd_quatf(angle: Float(tilt), axis: SIMD3<Float>(Float(lean.y), 0, Float(-lean.x)))
        let drawn = Double(Self.drawScale) * scale
        rig.body.scale = SIMD3<Float>(Float(sx * drawn), Float(sy * drawn), Float(sx * drawn))

        if let marker = rig.marker {
            Self.setEnabled(marker, puck.isActive)
            if rig.isMine, puck.isActive {
                let bob = reduceMotion ? 0 : Float(sin(time * 4)) * 2.5
                marker.position.y = Self.pointerHeight + bob
            }
        }

        // The contact shadow stays on the surface (and fades as the toy rises); gone once it is over the rim.
        let onPan = puck.isActive || position.length < Bumper.panRadius
        Self.setEnabled(rig.shadow, onPan)
        if onPan {
            rig.shadow.position = Self.world(position, y: Self.shadowY)
            let h = Float(max(height, 0))
            if abs(h - rig.shadowHeight) > 0.05 {
                rig.shadowHeight = h
                KitchenProps.settleContactShadow(rig.shadow, height: h, unit: 1)
            }
        }

        // The dash streak: fading discs behind it in its colour.
        let streak = puck.isActive && puck.isDashing && speed > 1
        for (k, trail) in rig.trails.enumerated() {
            Self.setEnabled(trail, streak)
            guard streak else { continue }
            let back = puck.velocity / speed * (-Double(k + 1) * Bumper.puckRadius * BumperStage.toyDrawScale * 0.55)
            trail.position = Self.world(position + back, y: Self.trailY + 0.1 * Float(k))
        }
    }

    /// The effect timer ring: as many bars as `BumperStage.effectRingBars` says, in the pickup's light colour.
    /// Touches entities only when the count or the kind changes (a twentieth of the effect, not every frame).
    private func updateTimer(_ rig: ToyRig, _ puck: Bumper.PuckView) {
        let kind = puck.isActive ? puck.effect : nil
        let bars = kind == nil ? 0 : BumperStage.effectRingBars(share: puck.effectShare)
        if kind != rig.timerKind, let kind {
            let material = KitchenMaterial.unlit(kind == .iron ? BumperColors.timerIron : BumperColors.timerJelly)
            for bar in rig.timerBars {
                if let model = bar as? ModelEntity { model.model?.materials = [material] }
            }
        }
        rig.timerKind = kind
        guard bars != rig.timerShown else { return }
        rig.timerShown = bars
        for (k, bar) in rig.timerBars.enumerated() { Self.setEnabled(bar, k < bars) }
    }

    private func hide(_ rig: ToyRig) {
        Self.setEnabled(rig.root, false)
        Self.setEnabled(rig.shadow, false)
        for t in rig.trails { Self.setEnabled(t, false) }
    }

    // MARK: Effects

    private func knockOut(at p: Vec2, aboutMe: Bool) {
        startShake(degrees: aboutMe ? 0.5 : 0.35)
        guard !reduceMotion else { return }
        var launched = 0
        let wanted = max(1, puffs.count / 2)
        for i in puffs.indices where !puffs[i].alive {
            var puff = puffs[i]
            puff.position = SIMD3<Float>(Float(p.x) + (rand() - 0.5) * 24, Self.ringY + 6, Float(p.y) + (rand() - 0.5) * 24)
            puff.velocity = SIMD3<Float>((rand() - 0.5) * 50, 55 + 45 * rand(), (rand() - 0.5) * 50)
            puff.age = 0
            puff.life = 0.7 + 0.4 * Double(rand())
            puff.alive = true
            puff.entity.position = puff.position
            puff.entity.scale = SIMD3<Float>(repeating: 0.5)
            Self.setEnabled(puff.entity, true)
            puffs[i] = puff
            launched += 1
            if launched >= wanted { break }
        }
    }

    private func spawnRing(at p: Vec2, strength: Double) {
        guard let i = rings.firstIndex(where: { !$0.alive }) else { return }
        rings[i].position = Self.world(p, y: Self.ringY)
        rings[i].age = 0
        rings[i].life = 0.32
        rings[i].reach = 28 * strength
        rings[i].alive = true
        rings[i].entity.position = rings[i].position
        rings[i].entity.scale = SIMD3<Float>(repeating: Float(Bumper.puckRadius) * Self.drawScale + 2)
        Self.setEnabled(rings[i].entity, true)
    }

    /// Bump rings widen and fade; puffs rise, swell and fade.
    private static func updateEffects(_ pool: inout [Effect], dt: Double, ring: Bool) {
        for i in pool.indices where pool[i].alive {
            pool[i].age += dt
            let k = pool[i].age / max(pool[i].life, 1e-3)
            if k >= 1 {
                pool[i].alive = false
                setEnabled(pool[i].entity, false)
                continue
            }
            let e = pool[i].entity
            if ring {
                let grow = 1 - (1 - k) * (1 - k)
                e.scale = SIMD3<Float>(repeating: Float(Bumper.puckRadius * BumperStage.toyDrawScale + 2
                                                         + pool[i].reach * grow))
            } else {
                pool[i].velocity *= Float(exp(-1.6 * dt))
                pool[i].position += pool[i].velocity * Float(dt)
                e.position = pool[i].position
                e.scale = SIMD3<Float>(repeating: Float(0.5 + 1.6 * k))
            }
            e.components.set(OpacityComponent(opacity: Float(1 - k)))
        }
    }

    // MARK: Camera

    /// The tabletop camera (`BumperStage`) on the shot of the moment, with an optional roll for the small knock-out
    /// nudge.
    private func placeCamera(roll: Float) {
        cameraRoll = roll
        let e = BumperStage.eye(for: follow.shot), t = BumperStage.target(for: follow.shot)
        camera.look(at: SIMD3<Float>(Float(t.x), Float(t.y), Float(t.z)),
                    from: SIMD3<Float>(Float(e.x), Float(e.y), Float(e.z)), relativeTo: nil)
        if roll != 0 { camera.orientation = camera.orientation * simd_quatf(angle: roll, axis: [0, 0, 1]) }
    }

    /// The vertical field of view for the view's shape: `BumperStage.fieldOfViewDegrees` on every phone (and
    /// before the first layout), a little wider on a squarer iPad screen so the whole pan fits with room either
    /// side for the stick and Bonk (`BumperStage.zoomOut`).
    private func applyFieldOfView() {
        let size = Vec2(Double(viewSize.width), Double(viewSize.height))
        let degrees = BumperStage.zoomedFieldOfViewDegrees(viewSize: size)
        camera.camera.fieldOfViewInDegrees = Float(degrees)
    }

    /// Keeps the toys in play (and the pickup) in the picture, as close as that allows, so they are big in a clash
    /// and the whole pan shows when they are spread across it; moves in with the shrinking heat, and in on the winner
    /// once a round is over. Eased, never per-frame jumps; the knock-out nudge below re-places it on the same shot.
    /// Under Reduce Motion it only follows the size of the safe surface.
    private func updateFraming(_ view: Bumper.PublicView, dt: Double) {
        let before = follow.shot
        if reduceMotion {
            follow.step(toward: .whole(liveRadius: view.radius), closing: 100, dt: dt)
        } else {
            var held = BumperStage.spots(for: view.pucks)
            if let pickup = view.pickup { held.append(pickup.position) }
            var goal = BumperStage.shot(holding: held, liveRadius: view.radius)
            var closing = BumperStage.ShotFollow.closing
            if view.phase == .roundOver, let winner = view.roundWinner.flatMap(view.puck), winner.isActive {
                let side = winnerSide ?? BumperStage.winnerSide(winner.position)
                winnerSide = side
                goal = BumperStage.shot(ofWinner: winner.position, side: side, liveRadius: view.radius)
                closing = BumperStage.ShotFollow.closingOnWinner
            } else {
                winnerSide = nil
            }
            let mustHold = view.phase == .fight ? view.pucks.filter(\.isActive).map(\.position) : []
            follow.step(toward: goal, mustHold: mustHold, closing: closing, dt: dt)
        }
        guard abs(follow.shot.radius - before.radius) > 0.01 || follow.shot.center.distance(to: before.center) > 0.01
        else { return }
        if shake == nil { placeCamera(roll: cameraRoll) }
    }

    /// Fades the name tag that would hide another toy (two toys one behind the other in a clash).
    private func updateTags(_ view: Bumper.PublicView, dt: Double) {
        for puck in view.pucks where puck.isActive {
            guard let rig = toys[puck.id], !rig.isMine, let tag = rig.marker else { continue }
            let hides = view.pucks.contains {
                $0.id != puck.id && $0.isActive
                    && BumperStage.tagHides(toy: puck.position, width: rig.tagWidth, other: $0.position,
                                            wasHiding: rig.tagHiding)
            }
            rig.tagHiding = hides
            let goal: Float = hides ? 0.15 : 1
            guard abs(rig.tagOpacity - goal) > 0.01 else { continue }
            rig.tagOpacity += (goal - rig.tagOpacity) * Float(1 - exp(-10 * dt))
            if abs(rig.tagOpacity - goal) <= 0.01 { rig.tagOpacity = goal }
            tag.components.set(OpacityComponent(opacity: rig.tagOpacity))
        }
    }

    /// A tiny roll (at most 0.5 degrees, docs/ART_DIRECTION.md 7) that settles in about half a second. Not under
    /// Reduce Motion.
    private func startShake(degrees: Float) {
        guard !reduceMotion else { return }
        shake = (time, degrees * .pi / 180)
    }

    private func updateShake() {
        guard let s = shake else { return }
        let age = time - s.started
        if age > 0.55 {
            shake = nil
            placeCamera(roll: 0)
            return
        }
        placeCamera(roll: s.amplitude * Float(exp(-age * 8) * sin(age * 40)))
    }

    // MARK: Helpers

    static func world(_ p: Vec2, y: Float) -> SIMD3<Float> { SIMD3(Float(p.x), y, Float(p.y)) }

    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }

    /// A small deterministic random number in 0..<1 for effect scatter.
    private func rand() -> Float {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        return Float(seed >> 8) / Float(1 << 24)
    }
}
#endif
