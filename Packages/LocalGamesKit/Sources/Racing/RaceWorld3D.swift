#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The race world as a 3D chase-cam scene, drawn from `RaceFrame`s (interpolated snapshots, my kart predicted) on
/// the circuit the host sent (`RaceFrame.circuit`). Every kart is built from its driver's kitchen parts
/// (`KartModel`) in their colour, and every other kart carries its driver's avatar and name on a little sign above
/// it, so you can see who is who on a call.
///
/// World mapping: the 2D world is y-down on screen, and 3D uses y-up, so a 2D point `(x, y)` sits at
/// `(x, 0, y)` in 3D and a 2D heading `h` (0 = +x, clockwise on screen) is a rotation of `-h` about +Y.
struct RaceWorld3DView: View {
    let client: RaceClient
    let clock: SystemClock
    let me: PlayerID
    let players: [PlayerInfo]
    /// `Race3DScene.init` is trivial on purpose: this default is re-evaluated (and thrown away) every time the
    /// parent body re-runs, which is on every network view. The real set-up happens once, in the make closure.
    @State private var scene = Race3DScene()

    var body: some View {
        let scene = self.scene, client = self.client, clock = self.clock, me = self.me
        let players = self.players
        RealityView { [scene] content in
            content.camera = .virtual
            // Every driver built ahead (meshes off the main thread), so seating them only clones.
            await ToyFigureLook.prewarm(KartDriver.requests(players))
            scene.setUp()
            // Build the circuit straight away when this phone already knows it, so the first frame drawn shows
            // the track (not an empty kitchen while the first snapshot is on its way).
            scene.prepare(client: client)
            content.add(scene.root)
            // Weak: the scene owns the subscription, so a strong capture would keep both alive after the race.
            // Driven by RealityKit's own render loop (never a SwiftUI timer), and paced by its frame interval so
            // motion is even at the display's full rate.
            scene.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak scene] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated {
                    guard let scene else { return }
                    scene.displayTime += delta
                    scene.update(frame: client.frame(wall: clock.now(), displayTime: scene.displayTime), me: me)
                }
            }
        } update: { _ in
            scene.me = me
            scene.players = players
        }
        .onGeometryChange(for: RaceFraming.Viewport.self) { proxy in
            // On an iPad the controls sit further in from the trailing edge and up from the bottom
            // (`ThumbReach`, zero on a phone), so the name cards' keep-out zones move with them.
            let w = Double(proxy.size.width), h = Double(proxy.size.height)
            let insets = proxy.safeAreaInsets
            return RaceFraming.Viewport(width: w, height: h, top: Double(insets.top), leading: Double(insets.leading),
                                        bottom: Double(insets.bottom) + ThumbReach.bottomInset(width: w, height: h),
                                        trailing: Double(insets.trailing) + ThumbReach.sideInset(width: w, height: h))
        } action: { viewport in
            scene.viewport = viewport
        }
        .background(KitchenPalette.wall.color)
    }
}

/// Owns the RealityKit entities and moves them every rendered frame.
@MainActor
final class Race3DScene {
    /// The camera's placement comes from `RaceFraming` (pure and unit-tested): the chase camera, held upright or
    /// sideways, and the countdown's grid shot that eases into it over the first moment after Go. The field of view
    /// is *horizontal* (a narrow portrait screen still shows the road side to side) and widens with speed.
    ///
    /// Sideways chase framing, on an 852 x 393 pt landscape phone: the horizontal FOV of 84 gives a vertical one of
    /// 2 atan(tan 42 x 393 / 852) = 45 degrees; the camera looks 11.7 degrees down (38 up, 74 + 90 = 164 to its
    /// target). My kart, 74 ahead and 38 below, sits 27 degrees down: 15 below the middle of the view, about 70%
    /// of the way down the screen, its 19-wide wheel track about 120 pt across (473 pt per unit-at-distance-1 / 78
    /// units). A spice jar 41 tall beside the rail 160 to the side passes at the screen's edge; the whisk's wires
    /// (154 high) clear the top of the view until they are about 600 away.

    /// The toy track's deck top above the cloth (`RaceTrackShape.deckTop`): the road, its pads, boxes and set
    /// pieces all sit on it.
    static let deckTop = Float(RaceTrackShape.deckTop)
    private static let paintY: Float = deckTop + 0.15
    private static let padY: Float = deckTop + 0.25

    /// Most marbles and flying items drawn at once (the host never has more marbles than this).
    private static let poolSize = RaceItems.maxTraps
    /// A cork lying along +x, wide end forward.
    private static let corkLie = simd_quatf(angle: -.pi / 2, axis: [0, 0, 1])

    /// Lazy, like `camera`, so a throwaway `Race3DScene` allocates no entities at all.
    private(set) lazy var root = Entity()
    /// Whose phone this is: my own kart gets no name sign (it would hide the road ahead).
    var me: PlayerID? {
        didSet {
            guard me != oldValue else { return }
            for id in Array(cars.keys) { updateBadge(for: id) }
        }
    }
    var players: [PlayerInfo] = [] {
        didSet {
            guard players != oldValue else { return }
            for id in Array(cars.keys) { updateBadge(for: id) }
        }
    }
    var subscription: EventSubscription?
    /// The screen and its safe area (for the camera and for keeping name cards off the HUD and the controls).
    var viewport = RaceFraming.Viewport(width: 852, height: 393)
    /// The view is wider than tall (the phone is sideways): use the wide camera.
    var isWide: Bool { viewport.width > viewport.height }
    /// Sum of RealityKit's frame intervals: the display's own clock, for `RaceClient.frame(wall:displayTime:)`.
    var displayTime: Double = 0
    /// `displayTime` at the last update (for the springs and particles, which step by real frame time).
    private var lastUpdate: Double?

    private lazy var camera = PerspectiveCamera()
    /// Where the camera was last frame (for culling effects and sizing name signs), what it looked at and its
    /// horizontal field of view.
    private var eye: SIMD3<Float> = .zero
    private var lookTarget: SIMD3<Float> = [1, 0, 0]
    private var fov: Float = 84
    /// Copies of every effect and item, drawn tiny in front of the camera for a few frames of the countdown so
    /// RealityKit compiles their shaders then, not the first time each one shows up mid-race (`warmUp`).
    private var warmer: Entity?
    private var warmFrames = 0
    private var warmed = false
    /// Each marble's road height, by where it lies (marbles never move, so the road under one is found once).
    private var marbleHeights: [Vec2: Float] = [:]
    /// Other racers' name cards are kept off the screen during the countdown and the camera's hand-off after Go.
    private var badgesAllowed = false
    /// The sky dome of the circuit on show (rebuilt with the circuit).
    private var sky: Entity?
    /// The kitchen lighting rig, relit for each circuit's mood (the Midnight Snack Cup's scenes are lit for night).
    private var lightRig: KitchenLighting.Rig?
    private var isSetUp = false
    private var trackEntity: Entity?
    /// `RaceCircuit.key` of the circuit built (a different layout of the same track id is rebuilt too).
    private var builtCircuit: Int?
    /// The built circuit's centreline frame (rights, berms, hills) for placing karts on the track's surface.
    private var shape: RaceTrackPieces.Frame?
    /// Scenery still to build for the current circuit, one stage per frame (the countdown hides it), so building
    /// a circuit never stalls a single frame for long.
    private var pending: [@MainActor () -> Void] = []
    private var cars: [PlayerID: CarRig] = [:]
    private var motions: [PlayerID: CarMotion] = [:]
    private var boxes: [Entity] = []
    /// Each box's resting height (the road's height under it on a hill).
    private var boxBase: [Float] = []
    private var marbles: [Entity] = []
    private var corks: [Entity] = []
    private var syrups: [SyrupRig] = []
    private var burners: [BurnerRig] = []
    /// The race clock the burners and a scene's hazards and platforms are drawn on.
    private var hazardClock = RaceSmoothClock()
    /// A scene track's own road, platforms, hazards and art (nil on a classic circuit).
    private var sceneWorld: RaceSceneWorld3D?
    private var lamps: [(off: Entity, red: Entity, green: Entity)] = []
    private var lampState = -1
    private var steams: [RaceTrackside.Steam] = []
    private var crumbs: [Crumb] = []
    private var crumbEntities: [Entity] = []
    private var nextCrumb = 0
    /// Droplets a kart's wheels throw up from a scene's special surfaces (gravy, mud, suds, melting ice cream,
    /// lemonade, a wet sink, the lawn), recycled like the crumbs; `splashTone` is the material each one wears now.
    private var splashes: [Crumb] = []
    private var splashEntities: [ModelEntity] = []
    private var splashTone: [UInt32] = []
    private var nextSplash = 0
    private var splashMaterials: [UInt32: any RealityKit.Material] = [:]
    private var marks: [Entity] = []
    private var nextMark = 0
    private var noise: UInt32 = 0x9E37_79B9

    /// A stove burner's moving parts: the orange glow that warns it is about to light, the ring of blue gas jets
    /// and the flame itself (a column stretched to height each frame).
    private struct BurnerRig {
        let feature: CourseFeature
        let glow: Entity
        let jets: Entity
        let flame: Entity
    }

    /// A falling Syrup Storm: the drop and its shrinking warning ring.
    private struct SyrupRig {
        let root: Entity
        let drop: Entity
        let ring: Entity
    }

    /// A crumb kicked up from a wheel.
    private struct Crumb {
        var position: SIMD3<Float> = .zero
        var velocity: SIMD3<Float> = .zero
        var floor: Float = 0
        var life: Float = 0
        /// A wet droplet flattens into a splat where it lands; a dry bit just settles.
        var wet = false
        var size: Float = 1
        /// A puff of flour: it billows (drifts back, swells and fades in the air) instead of falling.
        var puff = false
        var start: Float = 1
    }

    /// What a kart's name sign shows; it is redrawn only when this changes.
    private struct BadgeLook: Equatable {
        let look: AvatarLook
        let name: String
        let colorIndex: Int
        let isBot: Bool

        init(_ player: PlayerInfo) {
            look = player.displayLook
            name = player.name
            colorIndex = player.colorIndex
            isBot = player.isBot
        }
    }

    /// One kart and its effects.
    private struct CarRig {
        /// Placed at the kart's position and heading.
        let root: Entity
        /// Turned a little more for a drift's nose-in and a spin-out's twirl (purely visual).
        let chassis: Entity
        /// The kart model and its moving parts.
        let kart: KartModel.Rig
        /// Boost flames (one per exhaust) and the rocket's longer ones.
        let flames: [Entity]
        let rocketFlames: [Entity]
        /// Drift sparks for each charge tier (0 = charging).
        let sparks: [Entity]
        let shield: Entity
        let syrup: Entity
        /// The soft contact shadow (stretched along the kart by its holder), kept on the road under the kart when
        /// it leaves the ground.
        let contact: Entity
        let contactHolder: Entity
        /// The parts it was built from and the colour it was painted (a kart rebuilt between races, or built
        /// before its driver's colour arrived, is remade).
        let build: KartBuild
        let colorIndex: Int?
        /// The player's character at the wheel.
        let driver: KartDriver
        /// The avatar-and-name sign above another player's kart (always facing the camera).
        var badge: ModelEntity?
        var badgeLook: BadgeLook?
        var badgeScale: Float = 1
        /// The sign is showing (it is hidden over the HUD and the controls, and during the countdown).
        var badgeShown = true
        /// How solid another racer's kart is drawn for my camera (`RaceFraming.rivalOpacity`; a finished kart is
        /// drawn at half on top of this).
        var fade: Float = 1
    }

    /// Per-kart drawing state carried from frame to frame.
    private struct CarMotion {
        var motion = KartMotion()
        /// The centreline segment it was nearest last frame (for finding the road under it cheaply).
        var hint: Int?
        /// Where and how high it was drawn, and its nose tilt (for pitching up and down hills and jumps).
        var last: (position: Vec2, height: Double, pitch: Float)?
        /// Its sideways tilt on a banked lip (eased).
        var tilt: Float = 0
        var wobble = 0
        /// The last tyre-mark points of its two rear wheels while drifting.
        var markFrom: [SIMD3<Float>]?
        var crumbClock: Double = 0
        var splashClock: Double = 0
    }

    /// What is under a kart.
    private struct Ground {
        /// Hills and ramps (heights the physics knows).
        var ground: Double
        /// The toy track's surface: the deck, a lip, the step off the slab or the cloth.
        var surface: Double
        /// The sideways tilt the surface gives (radians about `tangent`).
        var tilt: Float
        var tangent: SIMD3<Float>
        /// Signed offset from the centreline.
        var lateral: Double
        /// Centreline distance (scene tracks only, for what the road is made of there).
        var distance: Double = 0
    }

    /// Free on purpose (see `RaceWorld3DView.scene`); `setUp()` does the real work.
    init() {}

    /// The kitchen light: fixed in the world (a chase camera turns all the time, and shadows swinging round the
    /// karts on every bend would read as the sun moving), from about where the old sun stood, the key 45 degrees up.
    private static let lightYaw: Float = 1.6
    /// Shadow range around the camera, like the old sun's 600.
    private static let shadowSpan: Float = 460

    /// Adds the camera, the kitchen lighting rig and the item and effect pools. Runs once, from the `RealityView`
    /// make closure. The sky comes with the first circuit.
    func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        camera.camera.near = 2
        camera.camera.fieldOfViewOrientation = .horizontal
        camera.camera.far = 9000
        camera.camera.fieldOfViewInDegrees = Float(RaceFraming.chaseTall.fov)
        root.addChild(camera)

        // Warm window key (the only shadow caster), cool fill and the generated image-based light.
        lightRig = KitchenLighting.install(on: root, unit: 1, focus: .zero, span: Self.shadowSpan,
                                           cameraYaw: Self.lightYaw)

        let marbleProto = Self.makeMarble()
        let corkProto = Self.makeCork()
        let dropProto = Self.makeSyrupDrop()
        let ringMesh = MeshResource.generateCylinder(height: 0.4, radius: 1)
        let ringMaterial = KitchenMaterial.unlit(KitchenPalette.syrup, opacity: 0.45)
        for _ in 0..<Self.poolSize {
            let marble = marbleProto.clone(recursive: true)
            marble.isEnabled = false
            root.addChild(marble)
            marbles.append(marble)

            let cork = Entity()
            let body = corkProto.clone(recursive: true)
            body.orientation = Self.corkLie
            body.position = [0, 6, 0]
            cork.addChild(body)
            cork.isEnabled = false
            root.addChild(cork)
            corks.append(cork)

            let syrup = Entity()
            let drop = dropProto.clone(recursive: true)
            let ring = ModelEntity(mesh: ringMesh, materials: [ringMaterial])
            ring.position = [0, Self.padY, 0]
            ring.components.set(DynamicLightShadowComponent(castsShadow: false))
            syrup.addChild(drop)
            syrup.addChild(ring)
            syrup.isEnabled = false
            root.addChild(syrup)
            syrups.append(SyrupRig(root: syrup, drop: drop, ring: ring))
        }

        // Crumbs kicked up by wheels (fewer on lower tiers), and tyre marks laid in drifts (only where the tier
        // draws see-through surfaces). Fixed pools, recycled: nothing is made per frame.
        let profile = GraphicsSettings.profile
        var crumbBatch = RaceBatch()
        crumbBatch.add("crumb", KitchenMaterial.matteFood(KitchenPalette.crust)) {
            $0.box([2.2, 1.4, 1.8], corner: 0.5, segments: 1)
        }
        let crumbProto = crumbBatch.entity(name: "crumb")
        for _ in 0..<profile.particles(28) {
            let crumb = crumbProto.clone(recursive: true)
            crumb.isEnabled = false
            root.addChild(crumb)
            crumbEntities.append(crumb)
            crumbs.append(Crumb())
        }
        if profile.transparency {
            let markMesh = MeshResource.generatePlane(width: 1, depth: 1)
            let markMaterial = KitchenMaterial.unlit(KitchenPalette.rubber, opacity: 0.26)
            for _ in 0..<profile.particles(36) {
                let mark = ModelEntity(mesh: markMesh, materials: [markMaterial])
                mark.components.set(DynamicLightShadowComponent(castsShadow: false))
                mark.isEnabled = false
                root.addChild(mark)
                marks.append(mark)
            }
        }
        // Splashes from a scene's special surfaces: one shared droplet mesh, its material set as it is thrown.
        let dropMesh = MeshResource.generateSphere(radius: 1.4)
        let dropMaterial = KitchenMaterial.glazedFood(KitchenPalette.chalk)
        for _ in 0..<profile.particles(30) {
            let drop = ModelEntity(mesh: dropMesh, materials: [dropMaterial])
            drop.components.set(DynamicLightShadowComponent(castsShadow: false))
            drop.isEnabled = false
            root.addChild(drop)
            splashEntities.append(drop)
            splashes.append(Crumb())
            splashTone.append(KitchenPalette.chalk.rgb)
        }
    }

    deinit {
        subscription?.cancel()
    }

    /// Builds the circuit `client` already knows (from the make closure, before the first frame), and points the
    /// camera down the grid, so the race screen opens on the track.
    func prepare(client: RaceClient) {
        guard let circuit = client.circuit, let course = client.course else { return }
        if builtCircuit != circuit.key { build(circuit, course: course) }
        let track = course.track
        // My grid slot if this phone is racing (pole otherwise): the first frame then already frames my kart.
        let mine = client.buffer.latestSnapshot?.cars.first(where: { $0.id == client.me })
        let anchor = mine.map { (position: $0.position, heading: $0.heading) }
            ?? RaceGrid.pose(slot: 0, track: track)
        let forward = Vec2(angle: anchor.heading)
        let rig = RaceFraming.rig(wide: isWide, countingDown: true, raceTime: 0)
        lookTarget = Self.world(anchor.position + forward * rig.lookAhead, y: 4 + Self.deckTop)
        eye = Self.world(anchor.position - forward * rig.back, y: Float(rig.height) + Self.deckTop)
        fov = Float(rig.fov)
        camera.camera.fieldOfViewInDegrees = fov
        camera.look(at: lookTarget, from: eye, relativeTo: nil)
    }

    func update(frame: RaceFrame?, me: PlayerID) {
        let dt = Float(min(max(displayTime - (lastUpdate ?? displayTime), 0), 0.1))
        lastUpdate = displayTime
        // One stage of scenery still to build, if any.
        if !pending.isEmpty { pending.removeFirst()() }
        guard let frame else { return }
        let view = frame.view
        let time = view.raceTime
        if self.me != me { self.me = me }   // before any kart is made, so mine never gets a sign
        if builtCircuit != frame.circuit.key { build(frame.circuit, course: frame.course) }
        let course = frame.course
        // Follow my car (or the leader when spectating). Found first: other karts are drawn relative to it.
        let focus = view.cars.first(where: { $0.id == me }) ?? view.cars.min { $0.place < $1.place }
        let countingDown = view.phase == .countdown
        let mineFocus = focus?.id == me
        let focusForward = Vec2(angle: focus?.heading ?? frame.cameraHeading)

        var seen = Set<PlayerID>()
        for car in view.cars {
            seen.insert(car.id)
            let player = players.first(where: { $0.id == car.id })
            let colorIndex = player?.colorIndex
            // Repaint only when a colour is actually known: a driver who left mid-race keeps their kart's paint
            // and their character.
            if let old = cars[car.id],
               old.build != car.kartBuild || (colorIndex != nil && old.colorIndex != colorIndex)
                || (player != nil && old.driver.look != player?.displayLook) {
                old.root.removeFromParent()
                cars[car.id] = nil
            }
            let rig = cars[car.id] ?? makeCar(for: car.id, build: car.kartBuild, colorIndex: colorIndex,
                                              look: player?.displayLook ?? AvatarLook.seeded(car.id.rawValue))
            var m = motions[car.id] ?? CarMotion()
            // On the deck, a kerb lip or the cloth; up a hill or a spoon ramp, or flying off one.
            let under = ground(for: car, motion: &m, course: course)
            let height = under.ground + car.height
            rig.root.position = Self.world(car.position, y: Float(under.surface + height))
            m.tilt += (under.tilt - m.tilt) * min(1, dt * 12)
            rig.root.orientation = simd_quatf(angle: m.tilt, axis: under.tangent)
                * Self.rotation(heading: car.heading)
                * simd_quatf(angle: pitch(&m, at: car.position, height: height), axis: [0, 0, 1])
            // Another racer's kart: hidden behind mine during the grid shot, see-through right in front of the
            // camera (`RaceFraming.rivalOpacity`). Quantised so the component is touched only when it changes.
            var fade: Float = 1
            if car.id != me, mineFocus, let focus {
                let along = (car.position - focus.position).dot(focusForward)
                let rival = RaceFraming.rivalOpacity(along: along, distance: Double(simd_distance(rig.root.position, eye)),
                                                     countingDown: countingDown, raceTime: time)
                fade = (Float(rival) * 20).rounded() / 20
            }
            // A kart that fell off a scene's edge fades out as it drops and back in as the tongs bring it.
            let fallFade = Float(RaceSceneRules.fallOpacity(left: car.kart.fall))
            let opacity = min(car.isFinished ? 0.5 : 1, fade) * fallFade
            sceneWorld?.tongs(for: car.id, at: rig.root.position, heading: car.heading, fall: car.kart.fall)
            Self.setEnabled(rig.root, opacity > 0.01)
            if rig.root.components[OpacityComponent.self]?.opacity != opacity {
                rig.root.components.set(OpacityComponent(opacity: opacity))
            }
            if rig.fade != fade, var updated = cars[car.id] {
                updated.fade = fade
                cars[car.id] = updated
            }
            // The contact shadow stays on the road and shrinks and fades as the kart leaves it (touched only while
            // the kart is in the air or just back down, so a kart on the road costs nothing here).
            let air = Float(max(car.height, 0))
            if air > 0 || rig.contact.scale.x != 1 {
                rig.contactHolder.position.y = 0.2 - air
                KitchenProps.settleContactShadow(rig.contact, height: air, unit: 1)
            }
            let kart = car.kart
            m.motion.advance(heading: car.heading, speed: car.speed, height: car.height, dt: Double(dt),
                             spinning: kart.spin > 0, bumped: kart.wobble > 0 && m.wobble == 0)
            m.wobble = kart.wobble
            Self.dress(rig, car: car, time: time)
            Self.animate(rig, motion: m.motion, car: car, dt: dt)
            // My driver looks back at the camera on the grid; everyone looks into the bends.
            rig.driver.steer(Float(m.motion.steer), glanceBack: countingDown && car.id == me, dt: dt)
            effects(rig, &m, car: car, under: under, dt: dt, course: course, events: frame.events,
                    theme: frame.circuit.theme)
            motions[car.id] = m
        }
        sceneWorld?.endTongs()
        for (id, rig) in cars where !seen.contains(id) {
            rig.root.removeFromParent()
            cars[id] = nil
            motions[id] = nil
        }
        updateCrumbs(dt: dt)
        updateSplashes(dt: dt)

        // Item boxes spin and bob; taken ones vanish until they come back.
        for (i, box) in boxes.enumerated() {
            let present = view.hasBox(i)
            Self.setEnabled(box, present)
            guard present else { continue }
            box.orientation = simd_quatf(angle: Float(time * 1.6) + Float(i), axis: [0, 1, 0])
            box.position.y = (i < boxBase.count ? boxBase[i] : 0) + Self.deckTop + 12 + Float(sin(time * 3 + Double(i))) * 2
        }
        // Stove burners glow, then flare up, on the race clock (`RaceBurner`), so every phone shows the same flame:
        // the host's newest clock run on smoothly between snapshots (`RaceSmoothClock`), not the drawn snapshot's,
        // which sits behind it. The throb and flicker run on the display's own clock.
        let hazardTime = hazardClock.advance(snapshot: frame.latest.raceTime, racing: frame.latest.phase == .racing,
                                             dt: Double(dt))
        let burnerRadius = Float(CourseFeature.burnerRadius)
        for (i, rig) in burners.enumerated() {
            let look = hazardTime > 0 ? RaceBurner.look(rig.feature, raceTime: hazardTime)
                : (phase: RaceBurner.Phase.off, through: 0.0)
            Self.setEnabled(rig.glow, look.phase != .off)
            Self.setEnabled(rig.jets, look.phase == .lit)
            Self.setEnabled(rig.flame, look.phase == .lit)
            switch look.phase {
            case .off:
                break
            case .warming:
                // The ring heats up: the glow spreads and throbs faster as it gets close to lighting.
                let through = Float(look.through)
                let throb = 0.85 + 0.15 * Float(sin(displayTime * (8 + 14 * look.through)))
                let spread = burnerRadius * (0.55 + 0.4 * through) * throb
                rig.glow.scale = [spread, 0.6, spread]
            case .lit:
                // Whoomph up, flicker, then die back down.
                let through = Float(look.through)
                let rise = min(1, through * 8) * min(1, (1 - through) * 5)
                let flicker = 1 + 0.12 * Float(sin(displayTime * 31 + Double(i) * 1.7))
                rig.glow.scale = [burnerRadius, 0.6, burnerRadius]
                rig.flame.scale = [flicker, 6 + 44 * rise * flicker, flicker]
            }
        }
        // A scene's platforms drift, its hazards warn and act, its art moves, on the same clock.
        sceneWorld?.update(time: hazardTime, displayTime: displayTime, events: frame.events)
        // Marbles and flying items come from fixed pools: no allocation per frame, and an entity is only switched
        // on or off when that actually changes.
        let traps = view.traps ?? []
        if marbleHeights.count > 4 * Self.poolSize { marbleHeights = [:] }
        for (i, marble) in marbles.enumerated() {
            let on = i < traps.count
            Self.setEnabled(marble, on)
            if on {
                let spot = traps[i].position
                let road = marbleHeights[spot] ?? Self.roadHeight(at: spot, course)
                marbleHeights[spot] = road
                marble.position = Self.world(spot, y: 7 + Self.deckTop + road)
                // A slow wobble so the swirl catches the light (each marble its own phase).
                marble.orientation = simd_quatf(angle: Float(time * 1.3) + Float(i) * 1.7, axis: [0, 1, 0])
            }
        }
        var corkCount = 0, syrupCount = 0
        for shot in view.shots ?? [] {
            switch shot.kind {
            case .cork:
                guard corkCount < corks.count else { continue }
                let cork = corks[corkCount]
                corkCount += 1
                Self.setEnabled(cork, true)
                cork.position = Self.world(shot.position, y: Self.deckTop + Self.roadHeight(at: shot.position, course))
                cork.orientation = Self.rotation(heading: shot.heading)
                // Spin the cork about its own long axis (spinning the holder would swing it under the road).
                cork.children.first?.orientation = Self.corkLie * simd_quatf(angle: Float(time * 20), axis: [0, 1, 0])
            case .syrup:
                guard syrupCount < syrups.count else { continue }
                let syrup = syrups[syrupCount]
                syrupCount += 1
                Self.setEnabled(syrup.root, true)
                let left = Float(shot.landsIn ?? 0) / Float(RaceItems.syrupFallSteps)
                syrup.root.position = Self.world(shot.position, y: Self.roadHeight(at: shot.position, course))
                syrup.drop.position = [0, Self.deckTop + 14 + 120 * left, 0]
                let r = 14 + 26 * left
                syrup.ring.scale = [r, 1, r]
            }
        }
        for i in corkCount..<corks.count { Self.setEnabled(corks[i], false) }
        for i in syrupCount..<syrups.count { Self.setEnabled(syrups[i].root, false) }
        updateLamps(view)

        // The camera, facing the smoothed camera heading: the grid shot during the countdown, easing into the
        // chase camera after Go (`RaceFraming.rig`).
        let anchor = focus.map(\.position) ?? frame.camera
        let forward = Vec2(angle: frame.cameraHeading)
        let rig = RaceFraming.rig(wide: isWide, countingDown: countingDown, raceTime: time)
        // Rise and fall with my kart over hills and jumps (a little less than it does in the air, so a jump
        // reads as a jump instead of the whole world dropping away). Lips and the step off the slab are left out,
        // so the view never bobs over a kerb.
        let lift = focus.map { Float((motions[$0.id]?.last?.height ?? 0) - $0.height * 0.35) } ?? 0
        lookTarget = Self.world(anchor + forward * rig.lookAhead, y: 4 + Self.deckTop + lift)
        eye = Self.world(anchor - forward * rig.back, y: Float(rig.height) + Self.deckTop + lift)
        camera.look(at: lookTarget, from: eye, relativeTo: nil)
        // The speed kick widens the view with speed, capped at +6 degrees vertically on this screen (none with
        // Reduce Motion on).
        // Eased (exact during the grid shot): a wall, a meatball or a boost changes speed in a single step, and an
        // unsmoothed view would zoom by several degrees in one frame.
        let wantFov = Float(RaceFraming.fov(rig, speedFraction: (focus?.speed ?? 0) / RacePhysics.params.maxSpeed,
                                            reduceMotion: UIAccessibility.isReduceMotionEnabled,
                                            width: viewport.width, height: viewport.height))
        fov = countingDown ? wantFov : fov + (wantFov - fov) * min(1, dt * 6)
        camera.camera.fieldOfViewInDegrees = fov
        warmUp(countingDown: countingDown, me: me)

        // No name cards while the lights count down and the camera swings in behind my kart.
        badgesAllowed = !countingDown && time >= RaceFraming.handOff * 0.8
        sizeBadges()
        for steam in steams where simd_distance(steam.origin, eye) < 1600 {
            RaceTrackside.animate(steam, time: displayTime)
        }
    }

    /// During the countdown, draws one copy of every item and effect (and each rival's kart see-through, as it is
    /// drawn when it passes right in front of the camera) a few centimetres across, just in front of the camera,
    /// for a few frames. RealityKit compiles a material's shader the first time it draws it; without this, the
    /// first boost, drift spark, cork, syrup, shield or see-through rival each stalls a frame mid-race.
    private func warmUp(countingDown: Bool, me: PlayerID) {
        if let warmer {
            warmFrames += 1
            if warmFrames >= 4 || !countingDown {
                warmer.removeFromParent()
                self.warmer = nil
            }
            return
        }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "KTGNoWarmUp") { return }
        #endif
        guard countingDown, !warmed, let mine = cars[me] else { return }
        warmed = true
        warmFrames = 0
        let group = Entity()
        var copies: [Entity] = []
        for pool in [marbles, corks, crumbEntities, marks] { if let first = pool.first { copies.append(first) } }
        if let syrup = syrups.first { copies.append(syrup.root) }
        if let splash = splashEntities.first { copies.append(splash) }
        if let burner = burners.first { copies += [burner.glow, burner.jets, burner.flame] }
        copies += mine.flames + mine.rocketFlames + mine.sparks + [mine.shield, mine.syrup]
        for (id, rig) in cars where id != me {
            let ghost = rig.root.clone(recursive: true)
            ghost.components.set(OpacityComponent(opacity: 0.5))
            ghost.isEnabled = true
            ghost.position = .zero
            group.addChild(ghost)
            if let badge = rig.badge { copies.append(badge) }
        }
        for source in copies {
            let copy = source.clone(recursive: true)
            copy.isEnabled = true
            copy.position = .zero
            group.addChild(copy)
        }
        // Inside the view (the camera looks down its -z), far past the near plane, and far too small to see.
        group.position = [0, 0, -40]
        group.scale = SIMD3(repeating: 0.004)
        camera.addChild(group)
        warmer = group
    }

    // MARK: Building a circuit

    /// The road and everything a kart touches or a player must read straight away (built now), then the room,
    /// the landmarks, the bridges and the scenery beside the road (queued, one per frame).
    private func build(_ circuit: RaceCircuit, course: RaceCourse) {
        trackEntity?.removeFromParent()
        pending = []
        warmed = false
        marbleHeights = [:]
        steams = []
        lampState = -1
        let entity = Entity()
        root.addChild(entity)
        trackEntity = entity
        let track = course.track
        let frame = RaceTrackPieces.Frame(track: track, course: course)
        shape = frame
        sceneWorld = course.scene.map {
            RaceSceneWorld3D(course: course, scene: $0, theme: circuit.theme, frame: frame, parent: entity)
        }
        // The kitchen at night for the Midnight Snack Cup, the warm kitchen everywhere else.
        lightRig?.apply(course.scene?.scene.cup == .midnight ? .night : .day)
        Self.makeTrack(circuit, course: course, frame: frame, into: entity, scene: sceneWorld != nil)
        let gantry = RaceTrackPieces.gantry(track: track, course: course, theme: circuit.theme)
        entity.addChild(gantry.entity)
        lamps = gantry.lamps
        boxes = Self.makeBoxes(course, in: entity)
        burners = Self.makeBurners(course, in: entity)
        boxBase = course.boxes.map { Float(course.roadHeight(atDistance: $0.distance)) }
        sky?.removeFromParent()
        // Above the kitchen's walls: the kit's warm wall-to-ceiling backdrop, sized to the room.
        let plan = RaceScenery.roomPlan(for: track)
        let dome = RaceKitchen.dome(plan)
        root.addChild(dome)
        sky = dome
        builtCircuit = circuit.key
        motions = [:]

        let seed = circuit.id.wireValue
        let bridges = RaceScenery.bridgeDistances(course)
        let landmarks = RaceScenery.landmarks(course, bridges: bridges, seed: seed)
        let profile = GraphicsSettings.profile
        if let sceneWorld {
            // A scene track: the kitchen round it, then the scene's own set dressing (its road, rails, platforms
            // and hazards are built already). The classic circuits' trackside furniture would sit in its way.
            pending = [
                { [weak entity] in
                    entity?.addChild(RaceKitchen.room(plan, seed: seed))
                    entity?.addChild(RaceKitchen.haze(plan))
                },
                { [weak sceneWorld] in sceneWorld?.buildArt() },
            ]
            return
        }
        pending = [
            { [weak entity] in
                // The kitchen: a butcher-block worktop, walls with cabinets, a window and everyday things, and warm
                // haze between the circuit and the walls (`RaceKitchen`, laid out by `RaceScenery`).
                entity?.addChild(RaceKitchen.room(plan, seed: seed))
                entity?.addChild(RaceKitchen.haze(plan))
            },
            { [weak self, weak entity] in
                // Big counter-top things right beside the road, for scale and speed; steam from the kettles.
                entity?.addChild(RaceKitchen.landmarks(landmarks))
                guard let self, let entity, profile.transparency else { return }
                let puff = MeshResource.generateSphere(radius: 6)
                let material = KitchenMaterial.unlit(KitchenPalette.chalk)
                for spout in RaceKitchen.kettleSpouts(landmarks) {
                    let steam = RaceTrackside.steam(at: spout, mesh: puff, material: material)
                    entity.addChild(steam.root)
                    self.steams.append(steam)
                }
            },
            { [weak entity] in
                guard let entity else { return }
                Self.addBridges(to: entity, at: bridges, course: course)
            },
            { [weak entity] in
                // Spice-jar rows and stacked crockery just outside the rails.
                let spots = RaceTrackShape.trackside(course, bridges: bridges, landmarks: landmarks, seed: seed)
                entity?.addChild(RaceTrackside.props(spots, course: course))
            },
            { [weak entity] in
                // Crumbs, cookie, peas, herb leaves and salt on the cloth (droplets on a tiled worktop), drifted
                // against the rail and the slab's edge with small spills here and there, merged per material
                // (`RaceSceneDressing.scatter`, the scene tracks' verge scatter).
                guard let entity else { return }
                let look: RaceScene.Surface.Look = circuit.theme.pattern == .tiles ? .ceramic
                    : (circuit.theme.pattern == .stripes ? .wood : .cloth)
                let n = frame.count
                let plan = RaceRoadPlan(looks: Array(repeating: look, count: n), gaps: Array(repeating: false, count: n),
                                        thickness: Array(repeating: nil, count: n),
                                        left: Array(repeating: .wall, count: n), right: Array(repeating: .wall, count: n),
                                        heights: frame.heights)
                entity.addChild(RaceSceneDressing.scatter(frame, plan: plan, seed: seed, density: profile.propDensity,
                                                          inner: Float(RaceTrackShape.slabEdge(halfWidth: frame.halfWidth)),
                                                          surface: 0.1, spills: 0.12))
            },
            { [weak entity] in
                guard let entity else { return }
                // Garnish and theme props across the cloth, each footprint clear of the rails, the loaf of a hill
                // and everything above (`RaceScenery.scatter`).
                let spots = RaceTrackShape.trackside(course, bridges: bridges, landmarks: landmarks, seed: seed)
                let scattered = RaceScenery.scatter(course, props: circuit.theme.props, bridges: bridges,
                                                    landmarks: landmarks, trackside: spots, seed: seed)
                Self.addProps(to: entity, theme: circuit.theme, spots: scattered)
            },
        ]
    }

    // MARK: Heights

    /// What is under `car`: hills and ramps, the toy track's surface at its offset from the centreline (the deck,
    /// a kerb lip, the step off the slab or the cloth), and the sideways tilt a banked lip gives.
    private func ground(for car: Racing.CarView, motion m: inout CarMotion, course: RaceCourse) -> Ground {
        let track = course.track
        let p = car.position
        let proj = m.hint.map { track.closestPoint(to: p, nearSegment: $0, window: RacePhysics.window(for: track)) }
            ?? track.closestPoint(to: p)
        m.hint = proj.segmentIndex
        let ground = course.groundHeight(at: p, distance: proj.distanceAlong)
        guard let shape, shape.count >= 3 else {
            return Ground(ground: ground, surface: RaceTrackShape.deckTop, tilt: 0, tangent: [1, 0, 0], lateral: 0)
        }
        if course.scene != nil {
            // A scene's road is flat out to its rails (or its open edges, the platforms in its gaps): no kerb lip.
            let direction = track.direction(atDistance: proj.distanceAlong)
            let lateral = (p - proj.point).dot(direction.perpendicular)
            return Ground(ground: ground, surface: RaceTrackShape.deckTop, tilt: 0,
                          tangent: SIMD3<Float>(Float(direction.x), 0, Float(direction.y)),
                          lateral: lateral.isFinite ? lateral : 0, distance: proj.distanceAlong)
        }
        let i = ((proj.segmentIndex % shape.count) + shape.count) % shape.count, j = (i + 1) % shape.count
        let direction = (shape.points[j] - shape.points[i]).normalized
        let lateral = (p - proj.point).dot(direction.perpendicular)
        let berm = shape.berms[i] + (shape.berms[j] - shape.berms[i]) * proj.t
        let surface = RaceTrackShape.surfaceHeight(lateral: lateral, berm: berm, halfWidth: shape.halfWidth)
        let slope = RaceTrackShape.surfaceSlope(lateral: lateral, berm: berm, halfWidth: shape.halfWidth)
        return Ground(ground: ground, surface: surface, tilt: Float(-atan(slope)),
                      tangent: SIMD3<Float>(Float(direction.x), 0, Float(direction.y)), lateral: lateral)
    }

    /// The nose-up (positive) or nose-down tilt for a kart drawn at `p`, `height` up (hills, ramps and air only):
    /// the slope it has just climbed or dropped, eased so a snapshot's jitter never shakes it.
    private func pitch(_ m: inout CarMotion, at p: Vec2, height: Double) -> Float {
        var pitch: Float = 0
        if let last = m.last {
            pitch = last.pitch
            let moved = last.position.distance(to: p)
            if moved > 0.4 && moved < 60 {
                let slope = Float(atan2(height - last.height, moved))
                pitch += (min(max(slope, -0.5), 0.5) - pitch) * 0.3
            }
        }
        m.last = (p, height, pitch)
        return pitch
    }

    /// The road's height at `p` (for marbles and flying items on a hilly circuit).
    static func roadHeight(at p: Vec2, _ course: RaceCourse) -> Float {
        guard !course.isFlat else { return 0 }
        return Float(course.roadHeight(atDistance: course.track.closestPoint(to: p).distanceAlong))
    }

    // MARK: Mapping

    static func world(_ p: Vec2, y: Float) -> SIMD3<Float> { SIMD3(Float(p.x), y, Float(p.y)) }

    /// Switches `entity` on or off, touching it only when that changes.
    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }

    static func rotation(heading: Double) -> simd_quatf { simd_quatf(angle: Float(-heading), axis: [0, 1, 0]) }

    /// The middle of the circuit's bounding box (where the ground, sky and horizon are centred).
    static func centre(of track: Track) -> Vec2 {
        guard let bounds = track.bounds else { return Vec2(0, 0) }
        return (bounds.min + bounds.max) * 0.5
    }

    // MARK: Cars

    private func makeCar(for id: PlayerID, build: KartBuild, colorIndex: Int?, look: AvatarLook) -> CarRig {
        let car = Entity()
        let chassis = Entity()
        car.addChild(chassis)
        // The model's forward is +x, like a 2D car at heading 0: the driver's kitchen kart in their colour.
        let kart = KartModel.make(build: build, colorIndex: colorIndex ?? 0)
        let driver = KartDriver(in: kart, look: look, colorIndex: colorIndex ?? 0)
        chassis.addChild(kart.model)
        // Everything on the chassis (the kart, its flames, sparks and syrup) is built at full size and drawn small.
        let size = KartModel.displayScale
        chassis.scale = [size, size, size]

        // Boost flames out of both exhausts: a hot core inside a longer flame, pointing backwards along -x. The
        // holder sits at the exhaust's tip, so stretching it along x lengthens the flame from there.
        func flame(_ outer: MeshResource, _ core: MeshResource, colour: HexColor, length: Float,
                   at tip: SIMD3<Float>) -> Entity {
            let holder = Entity()
            holder.position = tip
            let tipBack = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])   // a cone's tip from +y to -x
            let o = ModelEntity(mesh: outer, materials: [KitchenMaterial.unlit(colour)])
            o.orientation = tipBack
            o.position = [-length / 2, 0, 0]
            let c = ModelEntity(mesh: core, materials: [KitchenMaterial.unlit(RaceLook.flameCore)])
            c.orientation = tipBack
            c.position = [-length * 0.3, 0, 0]
            holder.addChild(o)
            holder.addChild(c)
            holder.components.set(DynamicLightShadowComponent(castsShadow: false))
            holder.isEnabled = false
            chassis.addChild(holder)
            return holder
        }
        let flames = KartModel.exhausts.map {
            flame(Self.flameMesh, Self.flameCoreMesh, colour: RaceLook.flame, length: 12, at: $0)
        }
        let rocketFlames = KartModel.exhausts.map {
            flame(Self.rocketMesh, Self.rocketCoreMesh, colour: RaceLook.rocketFlame, length: 24, at: $0)
        }

        // Drift sparks at both back wheels, one merged set per charge colour (fewer on lower graphics tiers).
        let sparkCount = GraphicsSettings.profile.particles(3)
        let sparks = RaceLook.sparks.enumerated().map { index, color -> Entity in
            var batch = RaceBatch()
            batch.add("spark\(index)", KitchenMaterial.unlit(color)) { g in
                for z in [-KartModel.rearTrack, KartModel.rearTrack] {
                    for k in 0..<sparkCount {
                        g.box([2.6, 2.6, 2.6], place: RaceGeometry.Place(at: [-10 - Float(k) * 3.5, 1.5 + Float(k), z],
                                                                         turn: simd_quatf(angle: Float(k) * 0.7, axis: [1, 1, 0])))
                    }
                }
            }
            let set = batch.entity(name: "sparks")
            set.isEnabled = false
            chassis.addChild(set)
            return set
        }

        let shield = ModelEntity(mesh: Self.shieldMesh, materials: [KitchenMaterial.enamel(tint: RaceLook.shield)])
        shield.position = [0, 9 * size, 0]
        shield.scale = [size, size, size]
        shield.components.set(OpacityComponent(opacity: 0.3))
        shield.components.set(DynamicLightShadowComponent(castsShadow: false))
        shield.isEnabled = false
        car.addChild(shield)

        let syrup = ModelEntity(mesh: Self.syrupMesh,
                                materials: [KitchenMaterial.glazedFood(KitchenPalette.syrup, opacity: 0.85)])
        syrup.position = [0, kart.top + 0.8, 0]
        syrup.isEnabled = false
        chassis.addChild(syrup)

        let contact = KitchenProps.contactShadow(radius: 18 * size)
        let contactHolder = Entity()
        contactHolder.scale = [1, 1, 0.72]
        contactHolder.position.y = 0.2
        contactHolder.addChild(contact)
        car.addChild(contactHolder)

        root.addChild(car)
        let rig = CarRig(root: car, chassis: chassis, kart: kart, flames: flames, rocketFlames: rocketFlames,
                         sparks: sparks, shield: shield, syrup: syrup, contact: contact, contactHolder: contactHolder,
                         build: build, colorIndex: colorIndex, driver: driver)
        cars[id] = rig
        updateBadge(for: id)
        return cars[id] ?? rig
    }

    private static let flameMesh = MeshResource.generateCone(height: 12, radius: 2.6)
    private static let flameCoreMesh = MeshResource.generateCone(height: 6, radius: 1.3)
    private static let rocketMesh = MeshResource.generateCone(height: 24, radius: 3.6)
    private static let rocketCoreMesh = MeshResource.generateCone(height: 12, radius: 1.8)
    private static let shieldMesh = MeshResource.generateSphere(radius: 20)
    private static let syrupMesh = MeshResource.generateBox(width: 18, height: 1.5, depth: 10, cornerRadius: 0.7)

    // MARK: Name signs

    /// How high over a kart's middle its name sign's foot hangs (clear of the tallest driver's head, about 20 up on the toaster).
    private static let badgeLift: Float = 23
    /// Sign height in world units at full size (a kart draws about 22 long; the sign is three times as wide).
    private static let badgeSize: Float = 12
    /// Within this distance of the camera a sign shrinks with the distance, so its size on screen never grows past
    /// what it is here: 36 x 12 units at 170 is about 100 x 33 pt on a landscape phone (473 pt per unit at
    /// distance 1). Without it, the kart just ahead on the grid wore a sign a third of the screen wide.
    private static let badgeFullSizeDistance: Float = 170

    /// Puts (or refreshes) the cream name card over another player's kart (avatar on their colour, name, shape
    /// mark); my own kart never gets one. Redrawn only when the player's avatar, name or colour changes.
    private func updateBadge(for id: PlayerID) {
        guard var rig = cars[id] else { return }
        guard id != me, let player = players.first(where: { $0.id == id }) else {
            rig.badge?.removeFromParent()
            rig.badge = nil
            rig.badgeLook = nil
            cars[id] = rig
            return
        }
        let look = BadgeLook(player)
        guard look != rig.badgeLook else { return }
        guard let badge = KitchenProps.nameBadge(for: player, height: Self.badgeSize) else { return }
        rig.badge?.removeFromParent()
        badge.position = [0, Self.badgeLift + Self.badgeSize / 2, 0]
        rig.root.addChild(badge)
        rig.badge = badge
        rig.badgeLook = look
        rig.badgeScale = -1   // sized, and shown if it fits, on the next frame
        badge.isEnabled = false
        rig.badgeShown = false
        cars[id] = rig
    }

    /// Shrinks the signs of karts near the camera (and lowers them to stay just over the kart), never letting one
    /// draw taller than a phone's (`RaceFraming.nameCardScale`), touching a sign only when its size changes by more
    /// than 2%, and shows a sign only where it is wholly on screen, clear of the HUD row, the controls and my kart
    /// (`RaceFraming.nameCardFits`) and clear of nearer karts' signs (`RaceFraming.visibleNameCards`), never on a
    /// see-through kart and never during the countdown.
    private func sizeBadges() {
        let to = lookTarget
        let screen = viewport
        let k = RaceFraming.pointsPerUnit(fov: Double(fov), width: screen.width)
        // First each sign's size and spot on screen, and whether it fits by itself; then the overlaps.
        var ids: [PlayerID] = []
        var scales: [Float] = []
        var rects: [RaceFraming.NameCardRect] = []
        var fits: [Bool] = []
        for (id, rig) in cars {
            guard rig.badge != nil else { continue }
            let distance = simd_distance(rig.root.position, eye)
            var s = min(max(distance / Self.badgeFullSizeDistance, 0.38), 1)
            var fit = badgesAllowed && rig.fade > 0.9
            var rect = RaceFraming.NameCardRect(x: 0, y: 0, halfWidth: 0, halfHeight: 0, depth: Double(distance))
            let c = rig.root.position + [0, Self.badgeLift + Self.badgeSize * s / 2, 0]
            if let p = RaceFraming.project((Double(c.x), Double(c.y), Double(c.z)),
                                           eye: (Double(eye.x), Double(eye.y), Double(eye.z)),
                                           target: (Double(to.x), Double(to.y), Double(to.z)),
                                           fov: Double(fov), width: screen.width, height: screen.height) {
                s = Float(RaceFraming.nameCardScale(distanceScale: Double(s), worldHeight: Double(Self.badgeSize),
                                                    depth: p.depth, pointsPerUnit: k))
                // The centre after the cap's shrink (the sign's foot stays put, so its middle drops a little).
                let drop = Double(Self.badgeSize) * Double(min(max(distance / Self.badgeFullSizeDistance, 0.38), 1)
                                                           - s) / 2 * k / p.depth
                let half = Double(Self.badgeSize * s) / 2 * k / p.depth
                rect = RaceFraming.NameCardRect(x: p.x, y: p.y + drop, halfWidth: half * 3, halfHeight: half,
                                                depth: p.depth)
                if fit {
                    fit = RaceFraming.nameCardFits(x: rect.x, y: rect.y, halfWidth: rect.halfWidth,
                                                   halfHeight: rect.halfHeight, in: screen, shown: rig.badgeShown)
                }
            } else {
                fit = false
            }
            ids.append(id)
            scales.append(s)
            rects.append(rect)
            fits.append(fit)
        }
        let fitting = fits.indices.filter { fits[$0] }
        let clear = RaceFraming.visibleNameCards(fitting.map { rects[$0] })
        var shows = Array(repeating: false, count: ids.count)
        for (n, i) in fitting.enumerated() { shows[i] = clear[n] }

        for (i, id) in ids.enumerated() {
            guard let rig = cars[id], let badge = rig.badge else { continue }
            var updated = rig
            let s = scales[i]
            if abs(s - rig.badgeScale) > 0.02 {
                badge.scale = [s, s, s]
                // The sign's bottom edge stays at `badgeLift`, just over the tallest kart's helmet.
                badge.position = [0, Self.badgeLift + Self.badgeSize * s / 2, 0]
                updated.badgeScale = s
            }
            Self.setEnabled(badge, shows[i])
            updated.badgeShown = shows[i]
            if updated.badgeScale != rig.badgeScale || updated.badgeShown != rig.badgeShown { cars[id] = updated }
        }
    }

    /// Shows a kart's drift, boost, spin, shield and syrup.
    private static func dress(_ rig: CarRig, car: Racing.CarView, time: Double) {
        let kart = car.kart
        var yaw = Float(kart.driftSide) * 0.3
        if kart.spin > 0 { yaw += 2 * .pi * (1 - Float(kart.spin) / Float(RaceKart.spinSteps)) }
        rig.chassis.orientation = simd_quatf(angle: -yaw, axis: [0, 1, 0])
        let flicker = 0.85 + 0.15 * Float(sin(time * 40))
        let stretch = 0.9 + 0.25 * Float(sin(time * 23 + 1))
        let boosting = kart.boost > 0 && kart.rocket == 0
        for f in rig.flames {
            setEnabled(f, boosting)
            if boosting { f.scale = [stretch, flicker, flicker] }
        }
        for f in rig.rocketFlames {
            setEnabled(f, kart.rocket > 0)
            if kart.rocket > 0 { f.scale = [stretch, flicker, flicker] }
        }
        let tier = kart.driftSide != 0 ? kart.driftTier : -1
        for (i, set) in rig.sparks.enumerated() {
            let on = i == tier
            setEnabled(set, on)
            if on { set.position.z = Float(sin(time * 31)) * 0.8 }
        }
        setEnabled(rig.shield, car.isShielded)
        if car.isShielded {
            let wobble = 1 + 0.04 * Float(sin(time * 9))
            rig.shield.scale = SIMD3<Float>(wobble, 1 / wobble, wobble) * KartModel.displayScale
        }
        setEnabled(rig.syrup, kart.sticky > 0)
    }

    /// Wheels roll and the front pair steer, the steering wheel turns, the body leans, squats and squashes on its
    /// springs (`KartMotion`), the toaster's toast pops up on a boost and the whisk fan spins.
    private static func animate(_ rig: CarRig, motion: KartMotion, car: Racing.CarView, dt: Float) {
        let k = rig.kart
        let spin = Float(motion.spin)
        let roll = simd_quatf(angle: spin, axis: [0, 0, 1])
        for wheel in k.spinners { wheel.orientation = roll }
        let steer = Float(motion.steer)
        let turn = simd_quatf(angle: -steer, axis: [0, 1, 0])
        for pivot in k.pivots { pivot.orientation = turn }
        k.steeringWheel?.orientation = KartModel.steeringTilt * simd_quatf(angle: steer * 2.2, axis: [1, 0, 0])
        let squash = Float(motion.squash)
        k.body.orientation = simd_quatf(angle: Float(motion.roll), axis: [1, 0, 0])
            * simd_quatf(angle: Float(motion.pitch), axis: [0, 0, 1])
        k.body.scale = [1 + 0.05 * squash, 1 - 0.1 * squash, 1 + 0.05 * squash]
        if let toast = k.toast {
            let rest = KartModel.toastRest - KartModel.bodyBase
            let target = rest + (car.kart.boost > 0 || car.kart.rocket > 0 ? KartModel.toastPop : 0)
            let y = toast.position.y + (target - toast.position.y) * min(1, dt * 14)
            if abs(y - toast.position.y) > 0.001 { toast.position.y = y }
        }
        k.fan?.orientation = simd_quatf(angle: spin * 1.7, axis: [1, 0, 0])
    }

    // MARK: Effects

    /// A small deterministic noise source for effects (visual only; never touches the game).
    private func random() -> Float {
        noise ^= noise << 13
        noise ^= noise >> 17
        noise ^= noise << 5
        return Float(noise % 10_000) / 10_000
    }

    /// Tyre marks behind a drifting kart on the deck, and crumbs kicked up when it drifts or runs on the cloth,
    /// for karts near the camera only.
    private func effects(_ rig: CarRig, _ m: inout CarMotion, car: Racing.CarView, under: Ground, dt: Float,
                         course: RaceCourse, events: RaceSceneMoment, theme: RaceTheme) {
        let kart = car.kart
        let near = simd_distance(rig.root.position, eye) < 520
        let moving = abs(car.speed) > 40 && car.height < 0.5 && !car.isFinished
        let drifting = kart.driftSide != 0
        let onDeck = abs(under.lateral) <= (shape?.halfWidth ?? 70)
        let onCloth = abs(under.lateral) > RaceTrackShape.slabEdge(halfWidth: shape?.halfWidth ?? 70) + 2
        guard near, moving else {
            m.markFrom = nil
            return
        }
        let turn = Self.rotation(heading: car.heading) * rig.chassis.orientation
        let wheel = SIMD3<Float>(-8.5, 0, KartModel.rearTrack) * KartModel.displayScale
        let wheels = [SIMD3<Float>(wheel.x, wheel.y, -wheel.z), wheel].map { rig.root.position + turn.act($0) }

        if drifting && onDeck && !marks.isEmpty {
            let points = wheels.map { $0 + [0, 0.12, 0] }
            if let from = m.markFrom, from.count == points.count {
                var laid = from
                for w in points.indices {
                    let d = points[w] - from[w]
                    let length = simd_length(SIMD2<Float>(d.x, d.z))
                    if length > 40 {
                        laid[w] = points[w]   // jumped (a respawn): start again
                    } else if length >= 9 {
                        let mark = marks[nextMark]
                        nextMark = (nextMark + 1) % marks.count
                        mark.position = (from[w] + points[w]) / 2
                        mark.orientation = simd_quatf(angle: atan2(-d.z, d.x), axis: [0, 1, 0])
                        mark.scale = [length, 1, 2.4]
                        Self.setEnabled(mark, true)
                        laid[w] = points[w]
                    }
                }
                m.markFrom = laid
            } else {
                m.markFrom = points
            }
        } else {
            m.markFrom = nil
        }

        // On a scene's special surface the wheels throw a little of it up: gravy, mud, suds, melting ice cream,
        // lemonade, water on the sink's steel, clippings on the lawn.
        if let scene = course.scene, onDeck, !splashEntities.isEmpty,
           let splash = RaceSpill.splash(for: scene.surface(atDistance: under.distance, events: events), theme: theme) {
            m.splashClock += Double(dt) * 34 * min(1, Double(abs(car.speed)) / 220)
            // Flour leaves a trail of soft puffs behind the wheels (`RaceSpill.puffs`).
            let puff = RaceSpill.puffs(scene.surface(atDistance: under.distance, events: events))
            while m.splashClock >= 1 {
                m.splashClock -= 1
                let wheel = wheels[Int(random() * 2) % 2]
                let local = puff ? SIMD3<Float>(-30 - random() * 30, 10 + random() * 16, (random() - 0.5) * 50)
                    : SIMD3<Float>(-25 - random() * 45, 30 + random() * 45, (random() - 0.5) * 70)
                var drop = Crumb()
                drop.position = wheel + [0, 1, 0]
                drop.velocity = turn.act(local)
                drop.floor = wheel.y + 0.4
                drop.life = puff ? 0.8 + random() * 0.4 : 0.45 + random() * 0.3
                drop.wet = splash.wet
                drop.size = puff ? 2.2 + random() * 1.4 : 0.6 + random() * 0.7
                drop.puff = puff
                drop.start = drop.life
                let entity = splashEntities[nextSplash]
                if splashTone[nextSplash] != splash.colour.rgb {
                    let material = splashMaterials[splash.colour.rgb] ?? (splash.wet
                        ? KitchenMaterial.glazedFood(splash.colour) : KitchenMaterial.matteFood(splash.colour))
                    splashMaterials[splash.colour.rgb] = material
                    entity.model?.materials = [material]
                    splashTone[nextSplash] = splash.colour.rgb
                }
                splashes[nextSplash] = drop
                entity.position = drop.position
                entity.scale = SIMD3<Float>(repeating: drop.size)
                Self.setEnabled(entity, true)
                nextSplash = (nextSplash + 1) % splashEntities.count
            }
        }

        guard !crumbEntities.isEmpty, drifting || onCloth else { return }
        m.crumbClock += Double(dt) * (onCloth ? 24 : 14)
        while m.crumbClock >= 1 {
            m.crumbClock -= 1
            let wheel = wheels[Int(random() * 2) % 2]
            let local = SIMD3<Float>(-40 - random() * 50, 45 + random() * 55, (random() - 0.5) * 60)
            var crumb = Crumb()
            crumb.position = wheel + [0, 1.2, 0]
            crumb.velocity = turn.act(local)
            crumb.floor = wheel.y + 0.6
            crumb.life = 0.5 + random() * 0.3
            let entity = crumbEntities[nextCrumb]
            crumbs[nextCrumb] = crumb
            entity.position = crumb.position
            entity.scale = [1, 1, 1]
            entity.orientation = simd_quatf(angle: random() * 6.28, axis: [0, 1, 0])
            Self.setEnabled(entity, true)
            nextCrumb = (nextCrumb + 1) % crumbEntities.count
        }
    }

    /// Moves the live splashes on: they fly back and up and fall; a wet one lands as a flat splat that shrinks
    /// away, a dry one settles and shrinks.
    private func updateSplashes(dt: Float) {
        guard dt > 0 else { return }
        for i in splashes.indices where splashes[i].life > 0 {
            var c = splashes[i]
            c.life -= dt
            let entity = splashEntities[i]
            if c.life <= 0 {
                Self.setEnabled(entity, false)
            } else if c.puff {
                // Billows: slows in the air, rises a touch, swells, then thins away.
                c.velocity *= max(0, 1 - 3 * dt)
                c.velocity.y += 10 * dt
                c.position += c.velocity * dt
                entity.position = c.position
                let s = c.size * (1 + 1.6 * (1 - c.life / max(c.start, 0.01))) * min(1, c.life / 0.25)
                entity.scale = [s, s * 0.8, s]
            } else {
                var landed = false
                c.velocity.y -= 420 * dt
                c.position += c.velocity * dt
                if c.position.y < c.floor {
                    c.position.y = c.floor
                    c.velocity = .zero
                    landed = true
                }
                entity.position = c.position
                let s = c.size * min(1, c.life / 0.2)
                entity.scale = landed && c.wet ? [s * 1.8, s * 0.25, s * 1.8] : [s, s, s]
            }
            splashes[i] = c
        }
    }

    /// Moves the live crumbs on: they fly back and up, fall, settle and shrink away.
    private func updateCrumbs(dt: Float) {
        guard dt > 0 else { return }
        for i in crumbs.indices where crumbs[i].life > 0 {
            var c = crumbs[i]
            c.life -= dt
            let entity = crumbEntities[i]
            if c.life <= 0 {
                Self.setEnabled(entity, false)
            } else {
                c.velocity.y -= 420 * dt
                c.position += c.velocity * dt
                if c.position.y < c.floor {
                    c.position.y = c.floor
                    c.velocity = .zero
                }
                entity.position = c.position
                let s = min(1, c.life / 0.18)
                entity.scale = [s, s, s]
            }
            crumbs[i] = c
        }
    }

    /// The start gantry's lamps: one more red each second of the countdown, all green at the start, then dark.
    private func updateLamps(_ view: Racing.PublicView) {
        guard !lamps.isEmpty else { return }
        let state: Int
        switch view.phase {
        case .countdown: state = min(3, max(1, 4 - Int(view.countdown.rounded(.up))))
        case .racing where view.raceTime < 1.5: state = 4
        default: state = 0
        }
        guard state != lampState else { return }
        lampState = state
        for (k, lamp) in lamps.enumerated() {
            let red = state >= 1 && state <= 3 && k < state
            let green = state == 4
            Self.setEnabled(lamp.red, red)
            Self.setEnabled(lamp.green, green)
            Self.setEnabled(lamp.off, !red && !green)
        }
    }

    // MARK: Track

    /// The tablecloth (or tiles, or a wooden table), the toy track (deck, kerb lips, slab sides, joint clips,
    /// guard rails and their shadows), boost pads, the start line and the set pieces on the road, all from the
    /// circuit the host sent (the road and the physics are untouched; only how it is dressed changed).
    /// With `scene`, only what sits on the road (pads, set pieces, the start line): a scene draws its own road
    /// (`RaceSceneWorld3D`).
    private static func makeTrack(_ circuit: RaceCircuit, course: RaceCourse, frame f: RaceTrackPieces.Frame,
                                  into entity: Entity, scene: Bool = false) {
        let track = course.track
        let theme = circuit.theme
        let points = f.points, rights = f.rights
        let n = points.count
        guard n >= 3 else { return }
        let wall = RaceTrackShape.railInner(halfWidth: f.halfWidth)
        let hs = f.heights
        let raised: (Int) -> Bool = { i in (hs?[i] ?? 0) > 0.01 || (hs?[(i + 1) % n] ?? 0) > 0.01 }

        func add(_ mesh: MeshResource?, _ material: any RealityKit.Material) {
            guard let mesh else { return }
            let e = ModelEntity(mesh: mesh, materials: [material])
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            entity.addChild(e)
        }

        if scene {
            addOnRoad(course: course, into: entity)
            return
        }
        // The table under the track: a linen gingham cloth, glazed tiles or a wooden table (`RaceLook.ground`),
        // covering the road and all its scenery, with world-space UVs so the pattern runs on under the raised
        // loaf of a hill without a seam.
        let plan = RaceScenery.roomPlan(for: track)
        let uv = RaceLook.uvScale(theme)
        let ground = RaceLook.ground(theme)
        let c = SIMD2<Float>(Float(plan.centre.x), Float(plan.centre.y))
        let hx = Float(plan.clothHalf.x), hz = Float(plan.clothHalf.y)
        let corners: [SIMD3<Float>] = [[c.x - hx, 0, c.y - hz], [c.x + hx, 0, c.y - hz],
                                       [c.x - hx, 0, c.y + hz], [c.x + hx, 0, c.y + hz]]
        var groundIdx: [UInt32] = []
        appendUpward(&groundIdx, corners, 0, 1, 2)
        appendUpward(&groundIdx, corners, 1, 3, 2)
        add(mesh(corners, groundIdx, normal: [0, 1, 0], uvScale: uv), ground)
        if let hs {
            // Over a hill the cloth is lifted too (the flat ground can't show through), and the raised loaf gets
            // golden crust sides down to the table.
            let band: (from: Double, to: Double) = (-wall - 60, wall + 60)
            add(strip(points, rights, from: band.from, to: band.to, y: 0.05, heights: hs, segments: raised, uvScale: uv),
                ground)
            let crust = RaceLook.doubleSided(KitchenPalette.crust, glossy: false)
            for side in [-1.0, 1.0] {
                add(wallMesh(points, rights, offset: side * (wall + 60), height: 0, heights: hs, from: 0, only: raised),
                    crust)
            }
        }

        // The deck: a ribbon of rolled fondant icing in the circuit's pastel, with piped icing beads along both
        // edges (no asphalt, no lane dashes, no painted kerbs: `RaceTrackLook`).
        add(RaceKitchen.ribbon(points, rights, along: f.along, lap: f.lap, piece: f.piece, from: -f.halfWidth,
                               to: f.halfWidth, y: deckTop, heights: hs),
            RaceKitchen.trackMaterial(theme))
        // Kerb lips, the slab's sides and clips, the guard rails and posts, and their shadows on the cloth, dressed
        // as toasted wafer, biscuit clips and sugar-glazed rails; a bead of piped icing along the slab's outer rim.
        let pieces = RaceTrackPieces.build(f, theme: theme, track: track, course: course)
        RaceKitchen.dress(pieces, theme: theme)
        entity.addChild(pieces)
        entity.addChild(RaceKitchen.icingEdge(f))
        addOnRoad(course: course, into: entity)
    }

    /// The boost pads, the kitchen set pieces and the start line.
    private static func addOnRoad(course: RaceCourse, into entity: Entity) {
        let track = course.track
        entity.addChild(makePads(course))
        let kitchen = TrackKit()
        for feature in course.obstacles {
            let piece = makeFeature(feature, meshes: kitchen)
            piece.position = world(feature.center, y: deckTop + Float(course.roadHeight(atDistance: feature.distance)))
            piece.orientation = rotation(heading: feature.heading)
            KitchenProps.castsShadows(piece, false)
            entity.addChild(piece)
        }
        entity.addChild(RaceKitchen.startRibbon(track, y: paintY + Float(course.roadHeight(atDistance: 0))))
    }

    // MARK: Kitchen set pieces

    /// Meshes and materials shared by every kitchen set piece of a circuit: the kitchen kit's cached recipes
    /// (wood, glazed butter, matte meat, brushed steel...) on a few unit meshes stretched to size.
    @MainActor
    private struct TrackKit {
        let wood = KitchenMaterial.wood(.light)
        let woodDark = KitchenMaterial.wood(.dark)
        /// The ramp's chevrons: unlit butter, readable from the chase camera.
        let stripe = KitchenMaterial.unlit(KitchenPalette.butter)
        let butter = KitchenMaterial.glazedFood(KitchenPalette.butter)
        let butterShine = KitchenMaterial.chalk(opacity: 0.85)
        let steak = KitchenMaterial.matteFood(HexColor(0x9E3D30))
        let grill = KitchenMaterial.matteFood(KitchenPalette.chocolate)
        let fat = KitchenMaterial.matteFood(HexColor(0xF6E9D4))
        let meatball = KitchenMaterial.matteFood(HexColor(0x7F4A2E))
        let herb = KitchenMaterial.matteFood(KitchenPalette.leaf)
        let steel = KitchenMaterial.steelBrushed
        let carrot = KitchenMaterial.matteFood(HexColor(0xE9782F))
        let cheese = KitchenMaterial.matteFood(HexColor(0xF2C45A))
        let butterDeep = KitchenMaterial.glazedFood(KitchenPalette.butter.mixed(with: KitchenPalette.crust, amount: 0.25))
        let bone = KitchenMaterial.matteFood(HexColor(0xEFE3CC))
        let sauce = KitchenMaterial.glazedFood(KitchenPalette.tomato)
        let parmesan = KitchenMaterial.matteFood(KitchenPalette.chalk)
        let iron = KitchenMaterial.enamel(tint: HexColor(0x2E2C2B))

        let box = MeshResource.generateBox(size: 1)
        let roundBox = MeshResource.generateBox(size: 1, cornerRadius: 0.12)
        let sphere = MeshResource.generateSphere(radius: 1)
        let cylinder = MeshResource.generateCylinder(height: 1, radius: 1)
        let cone = MeshResource.generateCone(height: 1, radius: 1)
    }

    /// One unit mesh stretched to `size`, at `position` in `parent`.
    @discardableResult
    private static func part(_ mesh: MeshResource, _ material: any RealityKit.Material, size: SIMD3<Float>,
                             at position: SIMD3<Float>, in parent: Entity, turn: simd_quatf? = nil) -> ModelEntity {
        let e = ModelEntity(mesh: mesh, materials: [material])
        e.scale = size
        e.position = position
        if let turn { e.orientation = turn }
        parent.addChild(e)
        return e
    }

    /// A spoon ramp, a butter slick, a steak or a meatball, in its own frame (+x along the road, y up).
    private static func makeFeature(_ f: CourseFeature, meshes m: TrackKit) -> Entity {
        let e = Entity()
        let half = f.halfSize
        let l = Float(half.length), w = Float(half.width)
        switch f.kind {
        case .ramp:
            // A giant wooden spoon: its bowl lies flat on the road and its handle is the ramp, rising to the lip.
            let lip = Float(CourseFeature.rampLip)
            let slope = atan2(lip, 2 * l)
            let handle = Entity()
            handle.position = [0, lip / 2, 0]
            handle.orientation = simd_quatf(angle: slope, axis: [0, 0, 1])
            e.addChild(handle)
            part(m.roundBox, m.wood, size: [2 * l / cos(slope), 2.4, 2 * w], at: [0, 0, 0], in: handle)
            // Bright chevrons pointing the way up (readable from the chase camera).
            for k in 0..<2 {
                for side in [-1, 1] as [Float] {
                    part(m.box, m.stripe, size: [14, 0.4, 3], at: [-8 + Float(k) * 16, 1.4, side * 5], in: handle,
                         turn: simd_quatf(angle: side * .pi / 4, axis: [0, 1, 0]))
                }
            }
            part(m.box, m.woodDark, size: [2.4, lip, 2 * w], at: [l - 1.2, lip / 2, 0], in: e)
            part(m.sphere, m.wood, size: [30, 2.2, w + 4], at: [-l - 26, 0.6, 0], in: e)
        case .butter:
            // A melting pat: a soft puddle with round, spreading edges, a firmer middle and glints on top. All of
            // it stays low, since karts drive over it.
            // The melted pool: an organic outline with a raised rim, drips over its edge and a lighter, glossier
            // middle (`RaceSpill`), stretched to the slick's footprint; the softened pat still in its middle.
            let radius = max(l, w, 1)
            let pool = RaceSpill.pool(radius: radius, kind: .butter, seed: Int(l * 7 + w))
            pool.scale = [l / radius, 1, w / radius]
            pool.position = [0, 0.15, 0]
            e.addChild(pool)
            part(m.roundBox, m.butterDeep, size: [l * 0.9, 0.8, w * 0.9], at: [0, 1.4, 0], in: e)
            for k in 0..<3 {
                part(m.box, m.butterShine, size: [l * 0.5, 0.3, 2], at: [-l * 0.5 + Float(k) * l * 0.5, 2.0, Float(k - 1) * w * 0.45], in: e)
            }
        case .steak:
            // A T-bone: a rounded cut with a rim of fat, the bone in a T across it, and grill marks.
            part(m.roundBox, m.fat, size: [2 * l, 1.6, 2 * w], at: [0, 0.9, 0], in: e)
            part(m.roundBox, m.steak, size: [2 * l - 3, 2.0, 2 * w - 4], at: [0, 1.3, -0.5], in: e)
            part(m.roundBox, m.bone, size: [2 * l * 0.7, 1.4, 2.6], at: [0, 2.6, w * 0.25], in: e)
            part(m.roundBox, m.bone, size: [2.6, 1.4, w * 1.1], at: [-l * 0.1, 2.6, -w * 0.25], in: e)
            for k in 0..<4 {
                part(m.box, m.grill, size: [2.2, 0.3, 2 * w * 0.7], at: [-l * 0.6 + Float(k) * l * 0.4, 2.4, -2], in: e,
                     turn: simd_quatf(angle: 0.5, axis: [0, 1, 0]))
            }
        case .meatball:
            let r = Float(CourseFeature.meatballRadius)
            part(m.sphere, m.meatball, size: [r, r * 0.92, r], at: [0, r * 0.85, 0], in: e)
            // Tomato sauce over the top with a drip down each side, grated cheese and basil.
            part(m.sphere, m.sauce, size: [r * 0.82, r * 0.42, r * 0.82], at: [0, r * 1.45, 0], in: e)
            for k in 0..<5 {
                let a = Float(k) * 1.26 + 0.3
                part(m.sphere, m.sauce, size: [r * 0.16, r * 0.34, r * 0.16],
                     at: [cos(a) * r * 0.88, r * 1.12, sin(a) * r * 0.88], in: e)
            }
            for k in 0..<6 {
                let a = Float(k) * 1.05
                part(m.box, m.parmesan, size: [1.6, 0.6, 1.0], at: [cos(a) * r * 0.32, r * 1.84, sin(a) * r * 0.32], in: e,
                     turn: simd_quatf(angle: a * 1.7, axis: [0, 1, 0]))
            }
            for k in 0..<3 {
                let a = Float(k) * 2.1
                part(m.box, m.herb, size: [3.0, 0.6, 1.8], at: [cos(a) * r * 0.2, r * 1.87, sin(a) * r * 0.2], in: e,
                     turn: simd_quatf(angle: a, axis: [0, 1, 0]))
            }
        case .burner:
            // A gas ring set into the road: a steel tray, a cast-iron cap and a star of grate arms over it. The
            // glow and the flame are separate (`makeBurners`), switched on the race clock.
            let r = Float(CourseFeature.burnerRadius)
            part(m.cylinder, m.steel, size: [r, 1.2, r], at: [0, 0.6, 0], in: e)
            part(m.cylinder, m.iron, size: [r * 0.45, 2.2, r * 0.45], at: [0, 1.3, 0], in: e)
            for k in 0..<4 {
                part(m.box, m.iron, size: [2 * r + 4, 1.4, 2.4], at: [0, 3.0, 0], in: e,
                     turn: simd_quatf(angle: Float(k) * .pi / 4, axis: [0, 1, 0]))
            }
        case .hill:
            break
        }
        return e
    }

    /// The glow, gas jets and flame of every stove burner on the course, placed on the road and switched off until
    /// `update` lights them.
    private static func makeBurners(_ course: RaceCourse, in parent: Entity) -> [BurnerRig] {
        let placed = course.obstacles.filter { $0.kind == .burner }
        guard !placed.isEmpty else { return [] }
        let disc = MeshResource.generateCylinder(height: 1, radius: 1)
        let cone = MeshResource.generateCone(height: 1, radius: 1)
        let glowing = KitchenMaterial.unlit(HexColor(0xFF5A1F), opacity: 0.85)
        let gas = KitchenMaterial.unlit(HexColor(0x4F8CFF), opacity: 0.9)
        let outer = KitchenMaterial.unlit(HexColor(0xFF7A1A), opacity: 0.8)
        let inner = KitchenMaterial.unlit(HexColor(0xFFD34D), opacity: 0.95)
        let r = Float(CourseFeature.burnerRadius)
        return placed.map { f in
            let root = Entity()
            root.position = world(f.center, y: deckTop + Float(course.roadHeight(atDistance: f.distance)))
            parent.addChild(root)
            let glow = ModelEntity(mesh: disc, materials: [glowing])
            glow.scale = [r, 0.6, r]
            glow.position = [0, 1.6, 0]
            glow.isEnabled = false
            root.addChild(glow)
            let jets = ModelEntity(mesh: disc, materials: [gas])
            jets.scale = [r * 0.8, 1.6, r * 0.8]
            jets.position = [0, 3.4, 0]
            jets.isEnabled = false
            root.addChild(jets)
            // A unit-tall column (an orange tongue round a yellow core) on top of the jets, stretched each frame.
            let flame = Entity()
            flame.position = [0, 4, 0]
            flame.isEnabled = false
            let tongue = ModelEntity(mesh: cone, materials: [outer])
            tongue.scale = [r * 0.85, 1, r * 0.85]
            tongue.position = [0, 0.5, 0]
            flame.addChild(tongue)
            let core = ModelEntity(mesh: cone, materials: [inner])
            core.scale = [r * 0.5, 0.7, r * 0.5]
            core.position = [0, 0.35, 0]
            flame.addChild(core)
            root.addChild(flame)
            KitchenProps.castsShadows(root, false)
            return BurnerRig(feature: f, glow: glow, jets: jets, flame: flame)
        }
    }

    /// Giant kitchen tools over the road (scenery only), at the spots `RaceScenery.bridgeDistances` picks
    /// (straight road away from ramps and hills, placed the same on every phone): the first is a balloon whisk
    /// whose wires arch over the road, the second a fork laid across on two cheese blocks. Both stand outside the
    /// guard rails, so nothing is ever in a kart's way.
    private static func addBridges(to entity: Entity, at distances: [Double], course: RaceCourse) {
        let track = course.track
        let wall = Float(RaceTrackShape.railInner(halfWidth: track.halfWidth))
        let cheese = KitchenMaterial.matteFood(HexColor(0xF2C45A))
        for (index, d) in distances.enumerated() {
            let pose = track.pose(atDistance: d)
            let bridge = Entity()
            if index.isMultiple(of: 2) {
                bridge.addChild(RaceTrackside.whiskArch(halfSpan: wall + 14))
            } else {
                let span = wall + 20, high: Float = 66
                var b = RaceBatch()
                b.add("cheese", cheese) { g in
                    for side in [Float(-1), 1] {
                        g.box([26, high, 22], corner: 2.5, place: RaceGeometry.Place(at: [0, high / 2, side * span]))
                    }
                }
                b.add(to: bridge)
                // The kit's fork (19 cm, tines along +X) at giant scale, turned to lie across the road (+X to -Z),
                // its handle over one cheese block and its tines over the other.
                let length = 2 * span + 40
                let fork = KitchenProps.fork(unit: length / 19)
                fork.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
                fork.position = [0, high, 0]
                bridge.addChild(fork)
            }
            bridge.position = world(pose.position, y: Float(course.roadHeight(atDistance: d)))
            bridge.orientation = rotation(heading: pose.heading)
            KitchenProps.castsShadows(bridge, false)
            entity.addChild(bridge)
        }
    }

    /// Every boost pad on the course, merged: glowing orange plates with three chalk chevrons pointing the way.
    static func makePads(_ course: RaceCourse) -> Entity {
        let l = Float(BoostPad.halfLength), w = Float(BoostPad.halfWidth)
        var b = RaceBatch()
        for pad in course.pads {
            let turn = rotation(heading: pad.heading)
            let centre = world(pad.center, y: padY + Float(course.roadHeight(atDistance: pad.distance)))
            b.add("pad", KitchenMaterial.unlit(RaceLook.pad)) {
                $0.box([l * 2, 0.4, w * 2], corner: 0.2, segments: 1, place: RaceGeometry.Place(at: centre, turn: turn))
            }
            b.add("arrow", KitchenMaterial.chalk(opacity: 1)) { g in
                for k in 0..<3 {
                    let x = -l + 14 + Float(k) * 16
                    for side in [-1.0, 1.0] as [Float] {
                        let local = SIMD3<Float>(x, 0.3, side * 5)
                        g.box([14, 0.5, 3], place: RaceGeometry.Place(
                            at: centre + turn.act(local),
                            turn: turn * simd_quatf(angle: side * .pi / 4, axis: [0, 1, 0])))
                    }
                }
            }
        }
        return b.entity(name: "pads")
    }

    /// A glass marble: a blue glass ball with a cream swirl round it and a smaller one across, radius 7.
    static func makeMarble() -> Entity {
        var b = RaceBatch()
        b.add("glass", KitchenMaterial.glazedFood(RaceLook.marble)) { $0.sphere(radius: 7, segments: 18, rings: 12) }
        b.add("swirl", KitchenMaterial.enamel(tint: KitchenPalette.chalk)) { g in
            g.torus(major: 6.6, minor: 0.9, segments: 24, sides: 6,
                    place: RaceGeometry.Place(turn: simd_quatf(angle: 0.5, axis: [1, 0, 0])))
            g.torus(major: 6.5, minor: 0.7, segments: 24, sides: 6,
                    place: RaceGeometry.Place(turn: simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
                                              * simd_quatf(angle: -0.7, axis: [1, 0, 0])))
        }
        return b.entity(name: "marble", shadows: true)
    }

    /// A wine cork along +Y, 17 long: tapered from 4.4 at the bottom to 5.5 at the top, with the wine stain on the
    /// narrow end (the end that sat in the bottle) and a dark ring just above it.
    static func makeCork() -> Entity {
        var b = RaceBatch()
        b.add("cork", KitchenMaterial.matteFood(RaceLook.cork)) {
            $0.lathe([[0, -8.5], [4.4, -8.5], [4.4, -8.5], [5.5, 7.6], [5.5, 7.6], [0, 7.6]], segments: 20)
        }
        b.add("stain", KitchenMaterial.matteFood(RaceLook.corkStain)) { g in
            g.cylinder(radius: 4.2, height: 0.3, segments: 20, place: RaceGeometry.Place(at: [0, -8.6, 0]))
            g.cylinder(radius: 4.6, height: 1.2, segments: 20, caps: false, place: RaceGeometry.Place(at: [0, -7.4, 0]))
        }
        return b.entity(name: "cork", shadows: true)
    }

    /// A drop of syrup, point up, 20 tall with its widest part (radius 8) low down; centred like the old ball.
    static func makeSyrupDrop() -> Entity {
        var b = RaceBatch()
        b.add("syrup", KitchenMaterial.glazedFood(KitchenPalette.syrup, opacity: 0.85)) {
            $0.lathe([[0, -8], [4.6, -7.2], [7.4, -4.6], [8, -1.2], [6.6, 3], [3.6, 7.4], [0, 12]], segments: 20)
        }
        b.add("shine", KitchenMaterial.chalk(opacity: 0.7)) {
            $0.sphere(radius: 1.6, segments: 10, rings: 6,
                      place: RaceGeometry.Place(at: [-4.3, 1.5, 5.7], scale: [0.7, 1.4, 0.7]))
        }
        return b.entity(name: "syrupDrop")
    }

    /// The item tins: a round biscuit tin in tomato enamel with a cream band, a butter-yellow lid scattered with
    /// sprinkles and a little knob (enabled, spun and bobbed in `update`), cloned from one. About the size of the
    /// old cube (19 across, 15 tall), centred on its middle.
    static func makeBoxes(_ course: RaceCourse, in parent: Entity) -> [Entity] {
        var b = RaceBatch()
        b.add("tin", KitchenMaterial.enamel(tint: RaceLook.tin)) {
            $0.cylinder(radius: 9.2, height: 11, segments: 24, place: RaceGeometry.Place(at: [0, -1.5, 0]))
        }
        b.add("band", KitchenMaterial.enamel(tint: KitchenPalette.chalk)) {
            $0.cylinder(radius: 9.45, height: 2.6, segments: 24, caps: false, place: RaceGeometry.Place(at: [0, -1.5, 0]))
        }
        b.add("lid", KitchenMaterial.enamel(tint: RaceLook.tinLid)) {
            $0.cylinder(radius: 9.9, height: 3, segments: 24, place: RaceGeometry.Place(at: [0, 5.2, 0]))
            // The knob on top.
            $0.sphere(radius: 2.2, segments: 12, rings: 8,
                      place: RaceGeometry.Place(at: [0, 7.2, 0], scale: [1, 0.7, 1]))
        }
        // Sprinkles round the lid, in the four glazes.
        for (k, glaze) in KitchenPalette.glazes.enumerated() {
            b.add("sprinkle\(k)", KitchenMaterial.enamel(tint: glaze)) { g in
                for j in 0..<3 {
                    let a = Float(k * 3 + j) * (2 * .pi / 12) + Float(j) * 0.35
                    let r: Float = j == 1 ? 4.6 : 7.1
                    g.box([2.6, 0.7, 0.9], corner: 0.3, segments: 1,
                          place: RaceGeometry.Place(at: [cos(a) * r, 6.9, sin(a) * r],
                                                    turn: simd_quatf(angle: a * 2.3, axis: [0, 1, 0])))
                }
            }
        }
        let proto = b.entity(name: "itemBox", shadows: true)
        return course.boxes.map { spot in
            let box = proto.clone(recursive: true)
            box.position = world(spot.center, y: deckTop + 12)
            parent.addChild(box)
            return box
        }
    }

    /// An upward-facing ribbon between lateral offsets `from` and `to` along the closed centreline, keeping only
    /// the segments `segments` accepts. With `uvScale`, it carries world-space texture coordinates (x and z times
    /// `uvScale`), so a tiled cloth lines up with the ground's.
    static func strip(_ points: [Vec2], _ rights: [Vec2], from: Double, to: Double, y: Float, heights: [Float]? = nil,
                      segments: (Int) -> Bool = { _ in true }, uvScale: Float? = nil) -> MeshResource? {
        let n = points.count
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for i in 0..<n where segments(i) {
            let j = (i + 1) % n
            let base = UInt32(positions.count)
            let yi = y + (heights?[i] ?? 0), yj = y + (heights?[j] ?? 0)
            positions += [world(points[i] + rights[i] * from, y: yi), world(points[i] + rights[i] * to, y: yi),
                          world(points[j] + rights[j] * from, y: yj), world(points[j] + rights[j] * to, y: yj)]
            appendUpward(&indices, positions, base, base + 1, base + 2)
            appendUpward(&indices, positions, base + 1, base + 3, base + 2)
        }
        return mesh(positions, indices, normal: [0, 1, 0], uvScale: uvScale)
    }

    /// A vertical fence along lateral offset `offset` (rendered double-sided).
    /// With `heights`, the fence follows the road over hills (its top is `height` above the road there); with
    /// `from`, its foot stays at that fixed height instead (a hill's crust side, from the table up to the road).
    /// With `depth`, its foot is that far below its top instead (a thin band, like a pan handle's edge).
    /// `only` keeps just some segments.
    static func wallMesh(_ points: [Vec2], _ rights: [Vec2], offset: Double, height: Float, heights: [Float]? = nil,
                         from fixedFoot: Float? = nil, depth: Float? = nil,
                         only: (Int) -> Bool = { _ in true }) -> MeshResource? {
        let n = points.count
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for i in 0..<n {
            let p = points[i] + rights[i] * offset
            let road = heights?[i] ?? 0
            let foot = depth.map { road + height - $0 } ?? fixedFoot ?? road
            positions += [world(p, y: foot), world(p, y: road + height)]
        }
        for i in 0..<n where only(i) {
            let a = UInt32(i * 2), b = UInt32(((i + 1) % n) * 2)
            indices += [a, b, a + 1, a + 1, b, b + 1]
        }
        return mesh(positions, indices, normal: nil)
    }

    /// Builds the props `RaceScenery.scatter` laid out across the cloth beyond the rails, the spice rows and the
    /// landmarks: herb pots and vegetables on boards, mugs and teacups, toy blocks, books, bath bubbles or
    /// lollipops, with kitchen garnish (carrots, cherry tomatoes, cookies, lemons, plates, bowls and giant cutlery)
    /// mixed in everywhere. Crockery, food and cutlery are the shared kitchen kit's props at counter-top scale (4.5
    /// to 5 units per cm, like the landmarks), so they match every other game's table; theme colours on props are
    /// softened toward cream so no prop wears a player's colour at full strength. Thinned on lower graphics tiers
    /// (the same ones on every phone of a tier).
    private static func addProps(to entity: Entity, theme: RaceTheme, spots: [RaceScenery.ScatterProp]) {
        let profile = GraphicsSettings.profile
        let colours = PropColours(main: RaceLook.softened(theme.prop), accent: RaceLook.softened(theme.propAlt),
                                  third: RaceLook.softened(theme.barrier))
        let meshes = PropMeshes()
        let kitchen = TrackKit()
        let props = Entity()
        props.name = "props"
        for (index, spot) in spots.enumerated() where profile.includesProp(at: index) {
            let prop = spot.garnish
                ? makeGarnish(kitchen, pick: spot.pick)
                : makeProp(theme.props, meshes: meshes, colours: colours, pick: spot.pick)
            prop.position = world(spot.position, y: 0)
            let scale = Float(spot.scale)
            prop.scale = [scale, scale, scale]
            prop.orientation = simd_quatf(angle: Float(spot.spin), axis: [0, 1, 0])
            props.addChild(prop)
        }
        // Static set dressing never casts (only moving heroes do), which also keeps the shadow pass cheap.
        KitchenProps.castsShadows(props, false)
        entity.addChild(props)
    }

    /// A circuit's three softened prop colours.
    private struct PropColours {
        let main: HexColor
        let accent: HexColor
        let third: HexColor
        var all: [HexColor] { [main, accent, third] }
    }

    /// Meshes shared by every theme prop of a circuit.
    @MainActor
    private struct PropMeshes {
        let block = MeshResource.generateBox(size: 30, cornerRadius: 2.5)
        let book = MeshResource.generateBox(width: 10, height: 56, depth: 40, cornerRadius: 1.2)
        let bubble = MeshResource.generateSphere(radius: 18)
        let stick = MeshResource.generateCylinder(height: 40, radius: 2.2)
        let candy = MeshResource.generateSphere(radius: 15)
    }

    /// Counter-top scale for the kitchen kit's props (`unit` = scene units per cm), the same as the landmarks
    /// beside the road (`RaceScenery.landmarkUnit`): a mug is 43 tall (a kart draws about 22 long, a 4 cm toy), a
    /// cookie 35 across. Each prop is built once per unit and then cloned, so keep these few and fixed.
    private enum PropUnit {
        static let crockery: Float = 4.5
        static let cutlery: Float = 4.5
        static let food: Float = 5
    }

    /// A carrot standing on end, a chopping board with broccoli on it, a cherry tomato, a cookie, a lemon, a plate,
    /// a bowl, or a giant fork, spoon or knife lying on the cloth. Each one's footprint is in
    /// `RaceScenery.scatterRadius`: keep the two in step.
    private static func makeGarnish(_ m: TrackKit, pick: Double) -> Entity {
        switch Int(pick * 10) {
        case 0:
            let g = Entity()
            part(m.cone, m.carrot, size: [10, 52, 10], at: [0, 26, 0], in: g)
            for k in 0..<3 {
                part(m.box, m.herb, size: [2.6, 15, 5], at: [0, 57, 0], in: g,
                     turn: simd_quatf(angle: Float(k) * 0.9 - 0.9, axis: [1, 0, 0]))
            }
            return g
        case 1: return produceBoard()
        case 2: return KitchenProps.fork(unit: PropUnit.cutlery)
        case 3: return KitchenProps.spoon(unit: PropUnit.cutlery)
        case 4: return KitchenProps.knife(unit: PropUnit.cutlery)
        case 5: return KitchenProps.cherryTomato(unit: 8)
        case 6: return KitchenProps.cookie(unit: PropUnit.food)
        case 7: return KitchenProps.lemon(unit: PropUnit.food)
        case 8: return KitchenProps.plate(unit: PropUnit.crockery)
        default: return KitchenProps.bowl(unit: PropUnit.crockery)
        }
    }

    /// A chopping board with a head of broccoli and a cherry tomato on it.
    private static func produceBoard() -> Entity {
        let g = Entity()
        g.addChild(KitchenProps.choppingBoard(unit: PropUnit.crockery))
        let broccoli = KitchenProps.broccoli(unit: PropUnit.crockery)
        broccoli.position = [-30, 9, 10]
        g.addChild(broccoli)
        let tomato = KitchenProps.cherryTomato(unit: 7)
        tomato.position = [40, 9, -20]
        g.addChild(tomato)
        return g
    }

    /// One of the circuit theme's props. Each one's footprint is in `RaceScenery.scatterRadius`: keep the two in
    /// step.
    private static func makeProp(_ style: RaceTheme.Props, meshes m: PropMeshes, colours: PropColours,
                                 pick: Double) -> Entity {
        let prop = Entity()
        func put(_ mesh: MeshResource, _ material: any RealityKit.Material, _ position: SIMD3<Float>) {
            let e = ModelEntity(mesh: mesh, materials: [material])
            e.position = position
            prop.addChild(e)
        }
        switch style {
        case .trees:
            // Garden things brought in to the kitchen: herbs in terracotta pots, vegetables on a board.
            return pick < 0.6 ? KitchenProps.pottedHerb(unit: PropUnit.crockery) : produceBoard()
        case .cups:
            // Mugs and teacups in cream or the theme's glaze.
            let glaze = pick < 0.5 ? KitchenPalette.ceramic : (pick < 0.75 ? colours.main : colours.accent)
            return Int(pick * 8).isMultiple(of: 2)
                ? KitchenProps.mug(unit: PropUnit.crockery, tint: glaze)
                : KitchenProps.teacup(unit: PropUnit.crockery, tint: glaze)
        case .blocks:
            // Painted wooden toy blocks.
            let paints = colours.all.map { KitchenMaterial.toyPaint($0) }
            put(m.block, paints[Int(pick * 3) % 3], [0, 15, 0])
            put(m.block, paints[(Int(pick * 3) + 1) % 3], [5, 45, 3])
            if pick > 0.5 { put(m.block, paints[(Int(pick * 3) + 2) % 3], [-2, 75, -2]) }
        case .books:
            let covers = colours.all.map { KitchenMaterial.matteFood($0) }
            for k in 0..<4 { put(m.book, covers[(k + Int(pick * 3)) % 3], [Float(k) * 10.5, 28, 0]) }
        case .bubbles:
            put(m.bubble, KitchenMaterial.ceramic(tint: colours.main), [0, 18, 0])
            put(m.bubble, KitchenMaterial.ceramic(tint: colours.main), [21, 12, 9])
            put(m.bubble, KitchenMaterial.ceramic(tint: colours.accent), [-9, 36, -6])
            // See-through bubbles only where the tier draws transparency.
            if GraphicsSettings.profile.transparency { prop.components.set(OpacityComponent(opacity: 0.75)) }
        case .candy:
            put(m.stick, KitchenMaterial.ceramic(tint: KitchenPalette.chalk), [0, 20, 0])
            put(m.candy, KitchenMaterial.glazedFood(pick < 0.5 ? colours.main : colours.accent), [0, 46, 0])
        }
        return prop
    }

    // MARK: Mesh helpers

    /// Appends triangle `a b c`, flipping its winding if needed so it faces up (+Y) and is lit from above.
    private static func appendUpward(_ indices: inout [UInt32], _ positions: [SIMD3<Float>],
                                     _ a: UInt32, _ b: UInt32, _ c: UInt32) {
        let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
        let normal = cross(pb - pa, pc - pa)
        indices += normal.y >= 0 ? [a, b, c] : [a, c, b]
    }

    private static func mesh(_ positions: [SIMD3<Float>], _ indices: [UInt32], normal: SIMD3<Float>?,
                             uvScale: Float? = nil) -> MeshResource? {
        guard !positions.isEmpty, !indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        if let normal { descriptor.normals = MeshBuffers.Normals(Array(repeating: normal, count: positions.count)) }
        if let uvScale {
            descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(positions.map { SIMD2<Float>($0.x, $0.z) * uvScale })
        }
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

#endif
