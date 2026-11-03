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
        RealityView { [scene] content in
            content.camera = .virtual
            scene.setUp()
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
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { wide in
            scene.isWide = wide
        }
        .background(Race3DScene.Palette.sky)
    }
}

extension UIColor {
    /// A theme colour from the platform-free game logic.
    convenience init(race rgb: RaceRGB, alpha: CGFloat = 1) {
        self.init(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: alpha)
    }
}

/// Owns the RealityKit entities and moves them every rendered frame.
@MainActor
final class Race3DScene {
    enum Palette {
        static let sky = Color(red: 0.55, green: 0.78, blue: 0.95)
        static let glass = UIColor(white: 0.12, alpha: 1)
        static let tyre = UIColor(white: 0.08, alpha: 1)
        static let pad = UIColor(red: 1, green: 0.55, blue: 0.12, alpha: 1)
        static let padArrow = UIColor(red: 1, green: 0.95, blue: 0.6, alpha: 1)
        static let gift = UIColor(red: 0.98, green: 0.42, blue: 0.62, alpha: 1)
        static let marble = UIColor(red: 0.35, green: 0.6, blue: 0.98, alpha: 1)
        static let cork = UIColor(red: 0.78, green: 0.58, blue: 0.36, alpha: 1)
        static let syrup = UIColor(red: 0.86, green: 0.52, blue: 0.12, alpha: 1)
        static let shield = UIColor(red: 0.45, green: 0.95, blue: 0.85, alpha: 1)
        static let flame = UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1)
        static let rocketFlame = UIColor(red: 1, green: 0.3, blue: 0.15, alpha: 1)
        /// The golden crust down the sides of a bread loaf hill.
        static let crust = UIColor(red: 0.8, green: 0.52, blue: 0.25, alpha: 1)
        /// Drift sparks: still charging, then blue, orange and purple.
        static let sparks: [UIColor] = [
            UIColor(white: 1, alpha: 1), UIColor(red: 0.3, green: 0.65, blue: 1, alpha: 1),
            UIColor(red: 1, green: 0.6, blue: 0.15, alpha: 1), UIColor(red: 0.8, green: 0.4, blue: 1, alpha: 1),
        ]
    }

    /// Chase camera: distance behind the car, height above it, and how far ahead of it the camera looks.
    /// High and close enough that my car and both kerbs stay in frame on a narrow portrait screen.
    static let cameraBack: Float = 70
    static let cameraHeight: Float = 45
    static let lookAhead: Float = 60
    /// *Horizontal* field of view at rest; it widens with speed for a sense of pace. Horizontal, so a narrow
    /// portrait screen still shows the road side to side.
    static let baseFOV: Float = 74
    static let speedFOV: Float = 10
    /// Sideways (the race is held landscape): a little lower and further back, looking further up the road, with a
    /// wider view, so the wide screen shows the bends coming and my kart sits in the lower middle, between thumbs.
    static let wideCameraBack: Float = 74
    static let wideCameraHeight: Float = 38
    static let wideLookAhead: Float = 90
    static let wideBaseFOV: Float = 84
    static let wideSpeedFOV: Float = 8

    // Layer heights, far enough apart to avoid z-fighting at a distance.
    private static let kerbY: Float = 0.3
    private static let roadY: Float = 0.6
    private static let paintY: Float = 0.9
    private static let padY: Float = 1.2

    /// Most marbles and flying items drawn at once (the host never has more marbles than this).
    private static let poolSize = 8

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
    /// The view is wider than tall (the phone is sideways): use the wide camera.
    var isWide = false
    /// Sum of RealityKit's frame intervals: the display's own clock, for `RaceClient.frame(wall:displayTime:)`.
    var displayTime: Double = 0

    private lazy var camera = PerspectiveCamera()
    private var sky: ModelEntity?
    private var isSetUp = false
    private var trackEntity: Entity?
    /// `RaceCircuit.key` of the circuit built (a different layout of the same track id is rebuilt too).
    private var builtCircuit: Int?
    private var cars: [PlayerID: CarRig] = [:]
    /// Per kart: the centreline segment it was nearest last frame (for finding the road's height under it cheaply),
    /// and where and how high it was drawn (for tilting its nose up and down hills and jumps).
    private var roadHints: [PlayerID: Int] = [:]
    private var lastDrawn: [PlayerID: (position: Vec2, height: Double, pitch: Float)] = [:]
    private var boxes: [Entity] = []
    /// Each box's resting height (the road's height under it on a hill).
    private var boxBase: [Float] = []
    private var marbles: [Entity] = []
    private var corks: [Entity] = []
    private var syrups: [SyrupRig] = []

    /// A falling Syrup Storm: the drop and its shrinking warning ring.
    private struct SyrupRig {
        let root: Entity
        let drop: Entity
        let ring: Entity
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
        let flame: Entity
        let rocketFlame: Entity
        /// Drift sparks for each charge tier (0 = charging).
        let sparks: [Entity]
        let shield: Entity
        let syrup: Entity
        /// The parts it was built from (a kart rebuilt between races is remade).
        let build: KartBuild
        /// The avatar-and-name sign above another player's kart (always facing the camera).
        var badge: ModelEntity?
        var badgeLook: BadgeLook?
    }

    /// Free on purpose (see `RaceWorld3DView.scene`); `setUp()` does the real work.
    init() {}

    /// The sky dome mesh, generated once per app.
    private static let skyMesh = MeshResource.generateSphere(radius: 8000)

    /// Adds the camera, sun, sky and the item pools. Runs once, from the `RealityView` make closure.
    func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        camera.camera.near = 2
        camera.camera.fieldOfViewOrientation = .horizontal
        camera.camera.far = 9000
        camera.camera.fieldOfViewInDegrees = Self.baseFOV
        root.addChild(camera)

        let sun = DirectionalLight()
        sun.light.intensity = 4000
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 600, depthBias: 2)
        sun.look(at: .zero, from: [300, 800, 200], relativeTo: nil)
        root.addChild(sun)

        let sky = ModelEntity(mesh: Self.skyMesh, materials: [Self.skyMaterial(RaceTheme.meadow.sky)])
        root.addChild(sky)
        self.sky = sky

        let marbleMesh = MeshResource.generateSphere(radius: 7)
        let marbleMaterial = SimpleMaterial(color: Palette.marble, roughness: 0.1, isMetallic: false)
        let corkMesh = MeshResource.generateCylinder(height: 16, radius: 5)
        let corkMaterial = SimpleMaterial(color: Palette.cork, roughness: 0.9, isMetallic: false)
        let dropMesh = MeshResource.generateSphere(radius: 8)
        let ringMesh = MeshResource.generateCylinder(height: 0.4, radius: 1)
        let syrupMaterial = SimpleMaterial(color: Palette.syrup, roughness: 0.2, isMetallic: false)
        for _ in 0..<Self.poolSize {
            let marble = ModelEntity(mesh: marbleMesh, materials: [marbleMaterial])
            marble.isEnabled = false
            root.addChild(marble)
            marbles.append(marble)

            let cork = Entity()
            let body = ModelEntity(mesh: corkMesh, materials: [corkMaterial])
            body.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])   // lying along +x
            body.position = [0, 6, 0]
            cork.addChild(body)
            cork.isEnabled = false
            root.addChild(cork)
            corks.append(cork)

            let syrup = Entity()
            let drop = ModelEntity(mesh: dropMesh, materials: [syrupMaterial])
            let ring = ModelEntity(mesh: ringMesh, materials: [UnlitMaterial(color: Palette.syrup)])
            ring.position = [0, Self.padY, 0]
            ring.components.set(OpacityComponent(opacity: 0.45))
            syrup.addChild(drop)
            syrup.addChild(ring)
            syrup.isEnabled = false
            root.addChild(syrup)
            syrups.append(SyrupRig(root: syrup, drop: drop, ring: ring))
        }
    }

    deinit {
        subscription?.cancel()
    }

    func update(frame: RaceFrame?, me: PlayerID) {
        guard let frame else { return }
        let view = frame.view
        let time = view.raceTime
        if self.me != me { self.me = me }   // before any kart is made, so mine never gets a sign
        if builtCircuit != frame.circuit.key {
            trackEntity?.removeFromParent()
            let entity = Self.makeTrack(frame.circuit, course: frame.course)
            root.addChild(entity)
            trackEntity = entity
            boxes = Self.makeBoxes(frame.course, in: entity)
            boxBase = frame.course.boxes.map { Float(frame.course.roadHeight(atDistance: $0.distance)) }
            sky?.model?.materials = [Self.skyMaterial(frame.circuit.theme.sky)]
            builtCircuit = frame.circuit.key
            roadHints = [:]
            lastDrawn = [:]
        }
        let course = frame.course

        var seen = Set<PlayerID>()
        for car in view.cars {
            seen.insert(car.id)
            if let old = cars[car.id], old.build != car.kartBuild {
                old.root.removeFromParent()
                cars[car.id] = nil
            }
            let rig = cars[car.id] ?? makeCar(for: car.id, build: car.kartBuild)
            // On the road, up a hill or a spoon ramp, or flying off one.
            let height = groundHeight(for: car.id, at: car.position, course: course) + car.height
            rig.root.position = Self.world(car.position, y: Self.roadY + Float(height))
            rig.root.orientation = Self.rotation(heading: car.heading)
                * simd_quatf(angle: pitch(for: car.id, at: car.position, height: height), axis: [0, 0, 1])
            let opacity: Float = car.isFinished ? 0.5 : 1
            if rig.root.components[OpacityComponent.self]?.opacity != opacity {
                rig.root.components.set(OpacityComponent(opacity: opacity))
            }
            Self.dress(rig, car: car, time: time)
        }
        for (id, rig) in cars where !seen.contains(id) {
            rig.root.removeFromParent()
            cars[id] = nil
            roadHints[id] = nil
            lastDrawn[id] = nil
        }

        // Item boxes spin and bob; taken ones vanish until they come back.
        for (i, box) in boxes.enumerated() {
            let present = view.hasBox(i)
            Self.setEnabled(box, present)
            guard present else { continue }
            box.orientation = simd_quatf(angle: Float(time * 1.6) + Float(i), axis: [0, 1, 0])
            box.position.y = (i < boxBase.count ? boxBase[i] : 0) + 12 + Float(sin(time * 3 + Double(i))) * 2
        }
        // Marbles and flying items come from fixed pools: no allocation per frame, and an entity is only switched
        // on or off when that actually changes.
        let traps = view.traps ?? []
        for (i, marble) in marbles.enumerated() {
            let on = i < traps.count
            Self.setEnabled(marble, on)
            if on { marble.position = Self.world(traps[i].position, y: 7 + Self.roadHeight(at: traps[i].position, course)) }
        }
        var corkCount = 0, syrupCount = 0
        for shot in view.shots ?? [] {
            switch shot.kind {
            case .cork:
                guard corkCount < corks.count else { continue }
                let cork = corks[corkCount]
                corkCount += 1
                Self.setEnabled(cork, true)
                cork.position = Self.world(shot.position, y: Self.roadHeight(at: shot.position, course))
                cork.orientation = Self.rotation(heading: shot.heading)
                    * simd_quatf(angle: Float(time * 20), axis: [1, 0, 0])
            case .syrup:
                guard syrupCount < syrups.count else { continue }
                let syrup = syrups[syrupCount]
                syrupCount += 1
                Self.setEnabled(syrup.root, true)
                let left = Float(shot.landsIn ?? 0) / Float(RaceItems.syrupFallSteps)
                syrup.root.position = Self.world(shot.position, y: Self.roadHeight(at: shot.position, course))
                syrup.drop.position = [0, 14 + 120 * left, 0]
                let r = 14 + 26 * left
                syrup.ring.scale = [r, 1, r]
            }
        }
        for i in corkCount..<corks.count { Self.setEnabled(corks[i], false) }
        for i in syrupCount..<syrups.count { Self.setEnabled(syrups[i].root, false) }

        // Follow my car (or the leader when spectating), facing the smoothed camera heading.
        let focus = view.cars.first(where: { $0.id == me }) ?? view.cars.min { $0.place < $1.place }
        let anchor = focus.map(\.position) ?? frame.camera
        let forward = Vec2(angle: frame.cameraHeading)
        let ahead = isWide ? Self.wideLookAhead : Self.lookAhead
        let back = isWide ? Self.wideCameraBack : Self.cameraBack
        let height = isWide ? Self.wideCameraHeight : Self.cameraHeight
        // Rise and fall with my kart over hills and jumps (a little less than it does in the air, so a jump
        // reads as a jump instead of the whole world dropping away).
        let lift = focus.map { Float((lastDrawn[$0.id]?.height ?? 0) - $0.height * 0.35) } ?? 0
        let target = Self.world(anchor + forward * Double(ahead), y: 4 + lift)
        let eye = Self.world(anchor - forward * Double(back), y: height + lift)
        camera.look(at: target, from: eye, relativeTo: nil)
        let speedFraction = Float(min(max((focus?.speed ?? 0) / RacePhysics.params.maxSpeed, 0), 1.25))
        camera.camera.fieldOfViewInDegrees = isWide ? Self.wideBaseFOV + Self.wideSpeedFOV * speedFraction
            : Self.baseFOV + Self.speedFOV * speedFraction
    }

    // MARK: Heights

    /// The height of the road, hill or spoon ramp under kart `id` at `p` (0 on a flat circuit).
    private func groundHeight(for id: PlayerID, at p: Vec2, course: RaceCourse) -> Double {
        guard !course.obstacles.isEmpty || !course.hills.isEmpty else { return 0 }
        var distance = 0.0
        if !course.hills.isEmpty {
            let track = course.track
            let proj = roadHints[id].map {
                track.closestPoint(to: p, nearSegment: $0, window: RacePhysics.window(for: track))
            } ?? track.closestPoint(to: p)
            roadHints[id] = proj.segmentIndex
            distance = proj.distanceAlong
        }
        return course.groundHeight(at: p, distance: distance)
    }

    /// The nose-up (positive) or nose-down tilt for kart `id` drawn at `p`, `height` up: the slope it has just
    /// climbed or dropped, eased so a snapshot's jitter never shakes it.
    private func pitch(for id: PlayerID, at p: Vec2, height: Double) -> Float {
        var pitch: Float = 0
        if let last = lastDrawn[id] {
            pitch = last.pitch
            let moved = last.position.distance(to: p)
            if moved > 0.4 && moved < 60 {
                let slope = Float(atan2(height - last.height, moved))
                pitch += (min(max(slope, -0.5), 0.5) - pitch) * 0.3
            }
        }
        lastDrawn[id] = (p, height, pitch)
        return pitch
    }

    /// The road's height at `p` (for marbles and flying items on a hilly circuit).
    static func roadHeight(at p: Vec2, _ course: RaceCourse) -> Float {
        guard !course.hills.isEmpty else { return 0 }
        return Float(course.roadHeight(atDistance: course.track.closestPoint(to: p).distanceAlong))
    }

    // MARK: Mapping

    static func world(_ p: Vec2, y: Float) -> SIMD3<Float> { SIMD3(Float(p.x), y, Float(p.y)) }

    /// Switches `entity` on or off, touching it only when that changes.
    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }

    static func rotation(heading: Double) -> simd_quatf { simd_quatf(angle: Float(-heading), axis: [0, 1, 0]) }

    private static func skyMaterial(_ rgb: RaceRGB) -> UnlitMaterial {
        var material = UnlitMaterial(color: UIColor(race: rgb))
        material.faceCulling = .front   // seen from inside
        return material
    }

    // MARK: Cars

    private func makeCar(for id: PlayerID, build: KartBuild) -> CarRig {
        let color = players.first(where: { $0.id == id }).map { UIColor(Color(player: $0)) } ?? .gray
        let paint = SimpleMaterial(color: color, roughness: 0.35, isMetallic: false)
        let car = Entity()
        let chassis = Entity()
        car.addChild(chassis)
        // The model's forward is +x, like a 2D car at heading 0: the driver's kitchen kart in their colour.
        let top = KartModel.addParts(to: chassis, build: build, paint: paint)

        // Boost flames out of the back (a cone pointing backwards along -x).
        func flame(_ color: UIColor, length: Float, radius: Float) -> Entity {
            let cone = ModelEntity(mesh: .generateCone(height: length, radius: radius), materials: [UnlitMaterial(color: color)])
            cone.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])   // tip toward -x
            cone.position = [-13 - length / 2, 5, 0]
            cone.isEnabled = false
            chassis.addChild(cone)
            return cone
        }
        let boostFlame = flame(Palette.flame, length: 14, radius: 4)
        let rocketFlame = flame(Palette.rocketFlame, length: 26, radius: 6)

        // Drift sparks at both back wheels, one set per charge colour.
        let sparkMesh = MeshResource.generateBox(size: 2.6)
        let sparks = Palette.sparks.map { color -> Entity in
            let set = Entity()
            let material = UnlitMaterial(color: color)
            for z in [-8.5, 8.5] as [Float] {
                for k in 0..<3 {
                    let s = ModelEntity(mesh: sparkMesh, materials: [material])
                    s.position = [-10 - Float(k) * 3.5, 1.5 + Float(k), z]
                    set.addChild(s)
                }
            }
            set.isEnabled = false
            chassis.addChild(set)
            return set
        }

        let shield = ModelEntity(mesh: .generateSphere(radius: 19),
                                 materials: [SimpleMaterial(color: Palette.shield, roughness: 0.1, isMetallic: false)])
        shield.position = [0, 7, 0]
        shield.components.set(OpacityComponent(opacity: 0.3))
        shield.isEnabled = false
        car.addChild(shield)

        let syrup = ModelEntity(mesh: .generateBox(width: 18, height: 1.5, depth: 13, cornerRadius: 0.7),
                                materials: [SimpleMaterial(color: Palette.syrup, roughness: 0.15, isMetallic: false)])
        syrup.position = [0, top + 0.8, 0]
        syrup.isEnabled = false
        chassis.addChild(syrup)

        root.addChild(car)
        let rig = CarRig(root: car, chassis: chassis, flame: boostFlame, rocketFlame: rocketFlame, sparks: sparks,
                         shield: shield, syrup: syrup, build: build)
        cars[id] = rig
        updateBadge(for: id)
        return cars[id] ?? rig
    }

    // MARK: Name signs

    /// Sign size in world units (a kart is 26 long) and how high above the road it floats.
    private static let badgeSize: (width: Float, height: Float) = (34, 24)
    private static let badgeHeight: Float = 34

    /// Puts (or refreshes) the avatar-and-name sign over another player's kart; my own kart never gets one.
    /// The picture is drawn once per look and only redrawn when the player's avatar, name or colour changes.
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
        guard let texture = Self.badgeTexture(player) else { return }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        if let badge = rig.badge {
            badge.model?.materials = [material]
        } else {
            let badge = ModelEntity(mesh: Self.badgeMesh, materials: [material])
            badge.position = [0, Self.badgeHeight, 0]
            badge.components.set(BillboardComponent())
            badge.components.set(DynamicLightShadowComponent(castsShadow: false))
            rig.root.addChild(badge)
            rig.badge = badge
        }
        rig.badgeLook = look
        cars[id] = rig
    }

    private static let badgeMesh = MeshResource.generatePlane(width: badgeSize.width, height: badgeSize.height)

    /// The sign's picture: the player's avatar over their name in a pill of their colour (no glass: it is a
    /// texture, drawn once).
    private static func badgeTexture(_ player: PlayerInfo) -> TextureResource? {
        let fill = Color(buttonPaletteIndex: player.colorIndex)
        let content = VStack(spacing: 4) {
            PlayerAvatarView(player: player, size: 84)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
            Text(player.name)
                .font(.system(size: 26, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: player.colorIndex))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 12)
                .padding(.vertical, 3)
                .background(Capsule().fill(fill))
                .overlay(Capsule().strokeBorder(.white.opacity(0.9), lineWidth: 2))
                .frame(maxWidth: 196)
        }
        .frame(width: 204, height: 144)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        return try? TextureResource.generate(from: image, options: .init(semantic: .color))
    }

    /// Shows a kart's drift, boost, spin, shield and syrup.
    private static func dress(_ rig: CarRig, car: Racing.CarView, time: Double) {
        let kart = car.kart
        var yaw = Float(kart.driftSide) * 0.3
        if kart.spin > 0 { yaw += 2 * .pi * (1 - Float(kart.spin) / Float(RaceKart.spinSteps)) }
        rig.chassis.orientation = simd_quatf(angle: -yaw, axis: [0, 1, 0])
        let flicker = 0.85 + 0.15 * Float(sin(time * 40))
        setEnabled(rig.flame, kart.boost > 0 && kart.rocket == 0)
        setEnabled(rig.rocketFlame, kart.rocket > 0)
        rig.flame.scale = [flicker, flicker, flicker]
        rig.rocketFlame.scale = [flicker, flicker, flicker]
        let tier = kart.driftSide != 0 ? kart.driftTier : -1
        for (i, set) in rig.sparks.enumerated() {
            let on = i == tier
            setEnabled(set, on)
            if on { set.position.z = Float(sin(time * 31)) * 0.8 }
        }
        setEnabled(rig.shield, car.isShielded)
        if car.isShielded {
            let wobble = 1 + 0.04 * Float(sin(time * 9))
            rig.shield.scale = [wobble, 1 / wobble, wobble]
        }
        setEnabled(rig.syrup, kart.sticky > 0)
    }

    // MARK: Track

    /// Ground, road, kerbs, centre dashes, boost pads, start line, barriers at the invisible wall, and the theme's
    /// giant props outside it, all from the circuit the host sent.
    static func makeTrack(_ circuit: RaceCircuit, course: RaceCourse) -> Entity {
        let track = course.track
        let theme = circuit.theme
        let entity = Entity()
        let points = track.centerline.points
        let n = points.count
        guard n >= 3 else { return entity }
        let rights: [Vec2] = (0..<n).map { i in
            (points[(i + 1) % n] - points[(i - 1 + n) % n]).normalized.perpendicular
        }
        let hw = track.halfWidth
        let wall = hw + RacePhysics.grassWidth
        // The road's height at every centreline point (bread loaf hills; all zero on a flat circuit).
        let hs: [Float]? = course.hills.isEmpty ? nil : (0..<n).map { i in
            Float(course.roadHeight(atDistance: track.centerline.distanceAlong(atSegmentStart: i)))
        }
        let raised: (Int) -> Bool = { i in (hs?[i] ?? 0) > 0.01 || (hs?[(i + 1) % n] ?? 0) > 0.01 }

        func add(_ mesh: MeshResource?, _ material: any RealityKit.Material) {
            guard let mesh else { return }
            entity.addChild(ModelEntity(mesh: mesh, materials: [material]))
        }
        func lit(_ c: UIColor, roughness: Float = 0.9) -> SimpleMaterial {
            SimpleMaterial(color: c, roughness: .float(roughness), isMetallic: false)
        }

        // Ground.
        let ground = ModelEntity(mesh: .generatePlane(width: 16000, depth: 16000),
                                 materials: [lit(UIColor(race: theme.ground))])
        if let bounds = track.bounds { ground.position = world((bounds.min + bounds.max) * 0.5, y: 0) }
        entity.addChild(ground)
        // A wide band of the theme's second ground colour along the road (the tablecloth, tiles or lawn edge).
        add(strip(points, rights, from: -wall - 60, to: wall + 60, y: 0.1, heights: hs, segments: { $0.isMultiple(of: 2) }),
            lit(UIColor(race: theme.groundAlt)))
        if let hs {
            // Over a hill the band's other stripes are lifted too (the flat ground can't show through), and the
            // raised loaf gets golden crust sides down to the table.
            add(strip(points, rights, from: -wall - 60, to: wall + 60, y: 0.05, heights: hs,
                      segments: { !$0.isMultiple(of: 2) && raised($0) }),
                lit(UIColor(race: theme.ground)))
            var crust = SimpleMaterial(color: Palette.crust, roughness: 0.85, isMetallic: false)
            crust.faceCulling = .none
            for side in [-1.0, 1.0] {
                add(wallMesh(points, rights, offset: side * (wall + 60), height: 0, heights: hs, from: 0, only: raised),
                    crust)
            }
        }

        add(strip(points, rights, from: -hw, to: hw, y: roadY, heights: hs), lit(UIColor(race: theme.road), roughness: 0.75))
        for side in [-1.0, 1.0] {
            let a = side * hw, b = side * (hw + 9)
            add(strip(points, rights, from: a, to: b, y: kerbY, heights: hs, segments: { $0.isMultiple(of: 2) }),
                lit(UIColor(race: theme.kerb)))
            add(strip(points, rights, from: a, to: b, y: kerbY, heights: hs, segments: { !$0.isMultiple(of: 2) }),
                lit(UIColor(race: theme.kerbAlt)))
        }
        add(strip(points, rights, from: -2, to: 2, y: paintY, heights: hs, segments: { $0.isMultiple(of: 2) }),
            UnlitMaterial(color: UIColor(white: 1, alpha: 0.8)))

        var barrierMaterial = SimpleMaterial(color: UIColor(race: theme.barrier), roughness: 0.6, isMetallic: false)
        barrierMaterial.faceCulling = .none
        for side in [-1.0, 1.0] {
            add(wallMesh(points, rights, offset: side * wall, height: 9, heights: hs), barrierMaterial)
        }

        for pad in course.pads {
            let entity3D = makePad(pad)
            entity3D.position.y += Float(course.roadHeight(atDistance: pad.distance))
            entity.addChild(entity3D)
        }
        let kitchen = KitchenMeshes()
        for feature in course.obstacles {
            let piece = makeFeature(feature, meshes: kitchen)
            piece.position = world(feature.center, y: Float(course.roadHeight(atDistance: feature.distance)))
            piece.orientation = rotation(heading: feature.heading)
            entity.addChild(piece)
        }
        entity.addChild(startLine(track))
        addKnifeBridges(to: entity, course: course, meshes: kitchen)
        addProps(to: entity, course: course, theme: theme, seed: circuit.id.wireValue, kitchen: kitchen)
        return entity
    }

    // MARK: Kitchen set pieces

    /// Meshes and materials shared by every kitchen piece and garnish of a circuit (built once per circuit).
    @MainActor
    private struct KitchenMeshes {
        let wood = SimpleMaterial(color: UIColor(red: 0.86, green: 0.63, blue: 0.38, alpha: 1), roughness: 0.7, isMetallic: false)
        let woodDark = SimpleMaterial(color: UIColor(red: 0.55, green: 0.34, blue: 0.18, alpha: 1), roughness: 0.8, isMetallic: false)
        let stripe = UnlitMaterial(color: UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1))
        let butter = SimpleMaterial(color: UIColor(red: 1, green: 0.89, blue: 0.42, alpha: 1), roughness: 0.15, isMetallic: false)
        let butterShine = UnlitMaterial(color: UIColor(red: 1, green: 0.97, blue: 0.75, alpha: 1))
        let steak = SimpleMaterial(color: UIColor(red: 0.62, green: 0.24, blue: 0.19, alpha: 1), roughness: 0.75, isMetallic: false)
        let grill = SimpleMaterial(color: UIColor(red: 0.26, green: 0.11, blue: 0.08, alpha: 1), roughness: 0.9, isMetallic: false)
        let fat = SimpleMaterial(color: UIColor(red: 0.98, green: 0.92, blue: 0.82, alpha: 1), roughness: 0.6, isMetallic: false)
        let meatball = SimpleMaterial(color: UIColor(red: 0.5, green: 0.29, blue: 0.18, alpha: 1), roughness: 0.95, isMetallic: false)
        let herb = SimpleMaterial(color: UIColor(red: 0.3, green: 0.66, blue: 0.26, alpha: 1), roughness: 0.8, isMetallic: false)
        let steel = SimpleMaterial(color: UIColor(red: 0.84, green: 0.86, blue: 0.9, alpha: 1), roughness: 0.25, isMetallic: true)
        let broccoli = SimpleMaterial(color: UIColor(red: 0.2, green: 0.55, blue: 0.22, alpha: 1), roughness: 0.85, isMetallic: false)
        let stalk = SimpleMaterial(color: UIColor(red: 0.64, green: 0.82, blue: 0.46, alpha: 1), roughness: 0.7, isMetallic: false)
        let carrot = SimpleMaterial(color: UIColor(red: 0.98, green: 0.55, blue: 0.14, alpha: 1), roughness: 0.6, isMetallic: false)
        let pea = SimpleMaterial(color: UIColor(red: 0.47, green: 0.8, blue: 0.3, alpha: 1), roughness: 0.4, isMetallic: false)
        let cheese = SimpleMaterial(color: UIColor(red: 1, green: 0.82, blue: 0.35, alpha: 1), roughness: 0.6, isMetallic: false)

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
    private static func makeFeature(_ f: CourseFeature, meshes m: KitchenMeshes) -> Entity {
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
            part(m.roundBox, m.butter, size: [2 * l, 1.4, 2 * w], at: [0, 0.9, 0], in: e)
            for k in 0..<3 {
                part(m.box, m.butterShine, size: [l * 0.5, 0.3, 2], at: [-l * 0.5 + Float(k) * l * 0.5, 1.7, Float(k - 1) * w * 0.45], in: e)
            }
        case .steak:
            part(m.roundBox, m.steak, size: [2 * l, 1.8, 2 * w], at: [0, 1.0, 0], in: e)
            part(m.roundBox, m.fat, size: [2 * l, 1.9, 5], at: [0, 1.0, w - 2], in: e)
            for k in 0..<4 {
                part(m.box, m.grill, size: [2.2, 0.3, 2 * w * 0.8], at: [-l * 0.6 + Float(k) * l * 0.4, 2.0, -2], in: e,
                     turn: simd_quatf(angle: 0.5, axis: [0, 1, 0]))
            }
        case .meatball:
            let r = Float(CourseFeature.meatballRadius)
            part(m.sphere, m.meatball, size: [r, r * 0.92, r], at: [0, r * 0.85, 0], in: e)
            for k in 0..<4 {
                let a = Float(k) * 1.7
                part(m.box, m.herb, size: [2.4, 0.8, 1.6], at: [cos(a) * r * 0.55, r * 1.6, sin(a) * r * 0.55], in: e,
                     turn: simd_quatf(angle: a, axis: [0, 1, 0]))
            }
        case .hill:
            break
        }
        return e
    }

    /// One or two giant butter knives laid across the road high overhead, resting on cheese blocks either side:
    /// a bridge to drive under (scenery only), on straight road away from ramps and hills, placed the same on
    /// every phone.
    private static func addKnifeBridges(to entity: Entity, course: RaceCourse, meshes m: KitchenMeshes) {
        let track = course.track
        let length = track.length
        guard length > 2400 else { return }
        let bend = RaceCourse.bendiness(track)
        let ds = length / Double(bend.count)
        var placed: [Double] = []
        for target in [0.38, 0.88] {
            var best: (d: Double, k: Double)?
            for i in bend.indices {
                let d = Double(i) * ds
                guard abs(d - target * length) < 0.15 * length, d > 600, d < length - 400, bend[i] < 1 / 500.0,
                      course.features.allSatisfy({ abs($0.distance - d) > ($0.kind == .hill ? 520 : 420) }),
                      placed.allSatisfy({ abs($0 - d) > 900 }) else { continue }
                let k = bend[i] + abs(d - target * length) * 1e-6
                if k < best?.k ?? .infinity { best = (d, k) }
            }
            guard let d = best?.d else { continue }
            placed.append(d)
            let pose = track.pose(atDistance: d)
            let bridge = Entity()
            let span = Float(track.halfWidth) + 34, high: Float = 66
            for side in [-1, 1] as [Float] {
                part(m.roundBox, m.cheese, size: [26, high, 22], at: [0, high / 2, side * span], in: bridge)
            }
            part(m.roundBox, m.steel, size: [20, 3, 2 * span + 30], at: [0, high + 1.5, -8], in: bridge)
            part(m.roundBox, m.woodDark, size: [12, 7, 70], at: [0, high + 2, span + 45], in: bridge)
            bridge.position = world(pose.position, y: 0)
            bridge.orientation = rotation(heading: pose.heading)
            bridge.components.set(DynamicLightShadowComponent(castsShadow: false))
            entity.addChild(bridge)
        }
    }

    /// A glowing orange pad with three arrows pointing the way.
    static func makePad(_ pad: BoostPad) -> Entity {
        let entity = Entity()
        let l = Float(BoostPad.halfLength), w = Float(BoostPad.halfWidth)
        let base = ModelEntity(mesh: .generateBox(width: l * 2, height: 0.4, depth: w * 2, cornerRadius: 0.2),
                               materials: [UnlitMaterial(color: Palette.pad)])
        entity.addChild(base)
        let arrowMaterial = UnlitMaterial(color: Palette.padArrow)
        let bar = MeshResource.generateBox(width: 14, height: 0.5, depth: 3)
        for k in 0..<3 {
            let x = -l + 14 + Float(k) * 16
            for side in [-1.0, 1.0] as [Float] {
                let stroke = ModelEntity(mesh: bar, materials: [arrowMaterial])
                stroke.position = [x, 0.3, side * 5]
                stroke.orientation = simd_quatf(angle: side * .pi / 4, axis: [0, 1, 0])
                entity.addChild(stroke)
            }
        }
        entity.position = world(pad.center, y: padY)
        entity.orientation = rotation(heading: pad.heading)
        return entity
    }

    /// The gift-wrapped sugar cubes (enabled and spun in `update`).
    static func makeBoxes(_ course: RaceCourse, in parent: Entity) -> [Entity] {
        let cube = MeshResource.generateBox(size: 16, cornerRadius: 2)
        let ribbonA = MeshResource.generateBox(width: 16.6, height: 16.6, depth: 3.5)
        let ribbonB = MeshResource.generateBox(width: 3.5, height: 16.6, depth: 16.6)
        let paper = SimpleMaterial(color: Palette.gift, roughness: 0.4, isMetallic: false)
        let ribbon = SimpleMaterial(color: .white, roughness: 0.3, isMetallic: false)
        return course.boxes.map { spot in
            let box = Entity()
            box.addChild(ModelEntity(mesh: cube, materials: [paper]))
            box.addChild(ModelEntity(mesh: ribbonA, materials: [ribbon]))
            box.addChild(ModelEntity(mesh: ribbonB, materials: [ribbon]))
            box.position = world(spot.center, y: 12)
            parent.addChild(box)
            return box
        }
    }

    /// An upward-facing ribbon between lateral offsets `from` and `to` along the closed centreline, keeping only
    /// the segments `segments` accepts.
    static func strip(_ points: [Vec2], _ rights: [Vec2], from: Double, to: Double, y: Float, heights: [Float]? = nil,
                      segments: (Int) -> Bool = { _ in true }) -> MeshResource? {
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
        return mesh(positions, indices, normal: [0, 1, 0])
    }

    /// A vertical fence along lateral offset `offset` (rendered double-sided).
    /// With `heights`, the fence follows the road over hills (its top is `height` above the road there); with
    /// `from`, its foot stays at that fixed height instead (a hill's crust side, from the table up to the road).
    /// `only` keeps just some segments.
    static func wallMesh(_ points: [Vec2], _ rights: [Vec2], offset: Double, height: Float, heights: [Float]? = nil,
                         from fixedFoot: Float? = nil, only: (Int) -> Bool = { _ in true }) -> MeshResource? {
        let n = points.count
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for i in 0..<n {
            let p = points[i] + rights[i] * offset
            let road = heights?[i] ?? 0
            positions += [world(p, y: fixedFoot ?? road), world(p, y: road + height)]
        }
        for i in 0..<n where only(i) {
            let a = UInt32(i * 2), b = UInt32(((i + 1) % n) * 2)
            indices += [a, b, a + 1, a + 1, b, b + 1]
        }
        return mesh(positions, indices, normal: nil)
    }

    /// The chequered start/finish strip across the road.
    static func startLine(_ track: Track) -> Entity {
        let pose = track.pose(atDistance: 0)
        let f = Vec2(angle: pose.heading), r = f.perpendicular
        let square = 10.0
        let columns = Int((track.halfWidth * 2 / square).rounded())
        var black: [SIMD3<Float>] = [], white: [SIMD3<Float>] = []
        var blackIdx: [UInt32] = [], whiteIdx: [UInt32] = []
        for row in 0..<2 {
            for col in 0..<columns {
                let a = Double(row) * square - square, b = -track.halfWidth + Double(col) * square
                let corners = [(a, b), (a + square, b), (a, b + square), (a + square, b + square)].map { u, v in
                    world(pose.position + f * u + r * v, y: paintY)
                }
                let isBlack = (row + col).isMultiple(of: 2)
                let base = UInt32(isBlack ? black.count : white.count)
                if isBlack {
                    black += corners
                    appendUpward(&blackIdx, black, base, base + 1, base + 2)
                    appendUpward(&blackIdx, black, base + 1, base + 3, base + 2)
                } else {
                    white += corners
                    appendUpward(&whiteIdx, white, base, base + 1, base + 2)
                    appendUpward(&whiteIdx, white, base + 1, base + 3, base + 2)
                }
            }
        }
        let line = Entity()
        if let m = mesh(black, blackIdx, normal: [0, 1, 0]) {
            line.addChild(ModelEntity(mesh: m, materials: [UnlitMaterial(color: .black)]))
        }
        if let m = mesh(white, whiteIdx, normal: [0, 1, 0]) {
            line.addChild(ModelEntity(mesh: m, materials: [UnlitMaterial(color: .white)]))
        }
        return line
    }

    /// Scatters the theme's giant props beyond the barriers (deterministically per circuit), never on or near any
    /// part of the road: broccoli trees, mugs, toy blocks, books, bath bubbles or lollipops, with kitchen garnish
    /// (carrots, peas, giant cutlery) mixed in everywhere.
    private static func addProps(to entity: Entity, course: RaceCourse, theme: RaceTheme, seed: Int,
                                 kitchen: KitchenMeshes) {
        let track = course.track
        var rng = SplitMix(seed: UInt64(bitPattern: Int64(seed) &+ 1) &* 0x9E37_79B9)
        let main = SimpleMaterial(color: UIColor(race: theme.prop), roughness: 0.6, isMetallic: false)
        let accent = SimpleMaterial(color: UIColor(race: theme.propAlt), roughness: 0.7, isMetallic: false)
        let third = SimpleMaterial(color: UIColor(race: theme.barrier), roughness: 0.6, isMetallic: false)
        let meshes = PropMeshes()
        let keepOut = track.halfWidth + RacePhysics.grassWidth + 25
        var distance = 0.0
        while distance < track.length {
            let pose = track.pose(atDistance: distance)
            let right = Vec2(angle: pose.heading).perpendicular
            for side in [-1.0, 1.0] where rng.next() < 0.7 {
                let offset = side * (keepOut + rng.next() * 260)
                let p = pose.position + right * offset + Vec2(angle: pose.heading) * ((rng.next() - 0.5) * 60)
                let near = track.closestPoint(to: p)
                guard near.distance > keepOut else { continue }
                let scale = Float(0.8 + rng.next() * 0.6)
                let pick = rng.next(), garnish = rng.next()
                // About a third of the scenery is kitchen garnish: carrots, peas and giant cutlery.
                let prop = garnish < 0.34
                    ? makeGarnish(kitchen, pick: pick)
                    : makeProp(theme.props, meshes: meshes, main: main, accent: accent, third: third, pick: pick,
                               kitchen: kitchen)
                // On a hill's raised loaf, stand on top of it.
                let onLoaf = near.distance < track.halfWidth + RacePhysics.grassWidth + 60
                prop.position = world(p, y: onLoaf ? Float(course.roadHeight(atDistance: near.distanceAlong)) : 0)
                prop.scale = [scale, scale, scale]
                prop.orientation = simd_quatf(angle: Float(rng.next() * 6.28), axis: [0, 1, 0])
                // Dozens of props sit outside the sun's shadow range anyway; skip them in the shadow pass.
                prop.components.set(DynamicLightShadowComponent(castsShadow: false))
                entity.addChild(prop)
            }
            distance += 70
        }
    }

    /// Meshes shared by every prop of a circuit.
    @MainActor
    private struct PropMeshes {
        let mug = MeshResource.generateCylinder(height: 26, radius: 12)
        let handle = MeshResource.generateBox(width: 4, height: 14, depth: 10, cornerRadius: 2)
        let block = MeshResource.generateBox(size: 18, cornerRadius: 1.5)
        let book = MeshResource.generateBox(width: 6, height: 34, depth: 24, cornerRadius: 0.8)
        let bubble = MeshResource.generateSphere(radius: 12)
        let stick = MeshResource.generateCylinder(height: 26, radius: 1.5)
        let candy = MeshResource.generateSphere(radius: 10)
    }

    /// A carrot standing on end, a pile of peas, or a giant fork, spoon or knife stood in the table.
    private static func makeGarnish(_ m: KitchenMeshes, pick: Double) -> Entity {
        let g = Entity()
        switch Int(pick * 5) {
        case 0:
            part(m.cone, m.carrot, size: [8, 40, 8], at: [0, 20, 0], in: g)
            for k in 0..<3 {
                part(m.box, m.herb, size: [2, 12, 4], at: [0, 44, 0], in: g,
                     turn: simd_quatf(angle: Float(k) * 0.9 - 0.9, axis: [1, 0, 0]))
            }
        case 1:
            for k in 0..<5 {
                let a = Float(k) * 1.26
                part(m.sphere, m.pea, size: [6, 6, 6], at: [cos(a) * 8, 5, sin(a) * 8], in: g)
            }
            part(m.sphere, m.pea, size: [6, 6, 6], at: [0, 13, 0], in: g)
        case 2:
            // A fork, tines up.
            part(m.roundBox, m.steel, size: [4, 40, 6], at: [0, 20, 0], in: g)
            part(m.roundBox, m.steel, size: [4, 4, 18], at: [0, 42, 0], in: g)
            for k in 0..<4 {
                part(m.box, m.steel, size: [2, 14, 2], at: [0, 50, -7.5 + Float(k) * 5], in: g)
            }
        case 3:
            // A spoon, bowl up.
            part(m.roundBox, m.steel, size: [4, 36, 5], at: [0, 18, 0], in: g)
            part(m.sphere, m.steel, size: [4, 12, 8], at: [0, 46, 0], in: g)
        default:
            // A knife, blade up.
            part(m.roundBox, m.woodDark, size: [5, 18, 6], at: [0, 9, 0], in: g)
            part(m.roundBox, m.steel, size: [2, 34, 9], at: [0, 35, 1.5], in: g)
        }
        return g
    }

    private static func makeProp(_ style: RaceTheme.Props, meshes m: PropMeshes, main: SimpleMaterial,
                                 accent: SimpleMaterial, third: SimpleMaterial, pick: Double,
                                 kitchen k: KitchenMeshes) -> Entity {
        let prop = Entity()
        func put(_ mesh: MeshResource, _ material: SimpleMaterial, _ position: SIMD3<Float>) {
            let e = ModelEntity(mesh: mesh, materials: [material])
            e.position = position
            prop.addChild(e)
        }
        switch style {
        case .trees:
            // Broccoli trees: a pale stalk and a cluster of florets.
            part(k.cylinder, k.stalk, size: [4, 22, 4], at: [0, 11, 0], in: prop)
            part(k.sphere, k.broccoli, size: [12, 10, 12], at: [0, 28, 0], in: prop)
            part(k.sphere, k.broccoli, size: [9, 8, 9], at: [9, 24, 4], in: prop)
            part(k.sphere, k.broccoli, size: [9, 8, 9], at: [-7, 25, -6], in: prop)
        case .cups:
            put(m.mug, pick < 0.5 ? main : accent, [0, 13, 0])
            put(m.handle, pick < 0.5 ? main : accent, [14, 13, 0])
        case .blocks:
            let materials = [main, accent, third]
            put(m.block, materials[Int(pick * 3) % 3], [0, 9, 0])
            put(m.block, materials[(Int(pick * 3) + 1) % 3], [3, 27, 2])
            if pick > 0.5 { put(m.block, materials[(Int(pick * 3) + 2) % 3], [-1, 45, -1]) }
        case .books:
            let materials = [main, accent, third]
            for k in 0..<4 { put(m.book, materials[(k + Int(pick * 3)) % 3], [Float(k) * 6.5, 17, 0]) }
        case .bubbles:
            put(m.bubble, main, [0, 12, 0])
            put(m.bubble, main, [14, 8, 6])
            put(m.bubble, accent, [-6, 24, -4])
            prop.components.set(OpacityComponent(opacity: 0.75))
        case .candy:
            put(m.stick, SimpleMaterial(color: .white, roughness: 0.5, isMetallic: false), [0, 13, 0])
            put(m.candy, pick < 0.5 ? main : accent, [0, 30, 0])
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

    private static func mesh(_ positions: [SIMD3<Float>], _ indices: [UInt32], normal: SIMD3<Float>?) -> MeshResource? {
        guard !positions.isEmpty, !indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        if let normal { descriptor.normals = MeshBuffers.Normals(Array(repeating: normal, count: positions.count)) }
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

/// Tiny deterministic generator for scenery placement (the same props on every phone, every race).
private struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    /// A uniform value in `[0, 1)`.
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}
#endif
