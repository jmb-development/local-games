#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The race world as a 3D chase-cam scene. It draws exactly the same `RaceFrame` as the 2D view (same snapshots,
/// same prediction), so it is purely a different camera: the game, physics and network traffic are unchanged.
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
            scene.players = players
        }
        .background(Race3DScene.Palette.sky)
    }
}

/// Owns the RealityKit entities and moves them every rendered frame.
@MainActor
final class Race3DScene {
    enum Palette {
        static let sky = Color(red: 0.55, green: 0.78, blue: 0.95)
        static let skyUI = UIColor(red: 0.55, green: 0.78, blue: 0.95, alpha: 1)
        static let grass = UIColor(red: 0.36, green: 0.62, blue: 0.32, alpha: 1)
        static let asphalt = UIColor(red: 0.27, green: 0.28, blue: 0.31, alpha: 1)
        static let kerbRed = UIColor(red: 0.86, green: 0.22, blue: 0.2, alpha: 1)
        static let kerbWhite = UIColor(white: 0.96, alpha: 1)
        static let barrier = UIColor(red: 0.2, green: 0.4, blue: 0.85, alpha: 1)
        static let trunk = UIColor(red: 0.45, green: 0.3, blue: 0.18, alpha: 1)
        static let leaves = UIColor(red: 0.18, green: 0.45, blue: 0.22, alpha: 1)
        static let glass = UIColor(white: 0.12, alpha: 1)
        static let tyre = UIColor(white: 0.08, alpha: 1)
    }

    /// Chase camera: distance behind the car, height above it, and how far ahead of it the camera looks.
    /// High and close enough that my car and both kerbs stay in frame on a narrow portrait screen.
    static let cameraBack: Float = 70
    static let cameraHeight: Float = 45
    static let lookAhead: Float = 60
    /// *Horizontal* field of view at rest; it widens with speed for a sense of pace. Horizontal, because the app
    /// is portrait-only and a vertical FOV would leave only a sliver of road visible side to side.
    static let baseFOV: Float = 74
    static let speedFOV: Float = 10

    // Layer heights, far enough apart to avoid z-fighting at a distance.
    private static let kerbY: Float = 0.3
    private static let roadY: Float = 0.6
    private static let paintY: Float = 0.9

    /// Lazy, like `camera`, so a throwaway `Race3DScene` allocates no entities at all.
    private(set) lazy var root = Entity()
    var players: [PlayerInfo] = []
    var subscription: EventSubscription?
    /// Sum of RealityKit's frame intervals: the display's own clock, for `RaceClient.frame(wall:displayTime:)`.
    var displayTime: Double = 0

    private lazy var camera = PerspectiveCamera()
    private var isSetUp = false
    private var trackEntity: Entity?
    private var builtTrackID: RaceTrackID?
    private var cars: [PlayerID: Entity] = [:]

    /// Free on purpose (see `RaceWorld3DView.scene`); `setUp()` does the real work.
    init() {}

    /// The sky dome mesh, generated once per app.
    private static let skyMesh = MeshResource.generateSphere(radius: 8000)

    /// Adds the camera, sun and sky. Runs once, from the `RealityView` make closure.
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

        var skyMaterial = UnlitMaterial(color: Palette.skyUI)
        skyMaterial.faceCulling = .front   // seen from inside
        let sky = ModelEntity(mesh: Self.skyMesh, materials: [skyMaterial])
        root.addChild(sky)
    }

    deinit {
        subscription?.cancel()
    }

    func update(frame: RaceFrame?, me: PlayerID) {
        guard let frame else { return }
        if builtTrackID != frame.trackID {
            trackEntity?.removeFromParent()
            let entity = Self.makeTrack(RaceTracks.track(frame.trackID), seed: frame.trackID.wireValue)
            root.addChild(entity)
            trackEntity = entity
            builtTrackID = frame.trackID
        }

        var seen = Set<PlayerID>()
        for car in frame.view.cars {
            seen.insert(car.id)
            let entity = cars[car.id] ?? makeCar(for: car.id)
            entity.position = Self.world(car.position, y: Self.roadY)
            entity.orientation = Self.rotation(heading: car.heading)
            let opacity: Float = car.isFinished ? 0.5 : 1
            if entity.components[OpacityComponent.self]?.opacity != opacity {
                entity.components.set(OpacityComponent(opacity: opacity))
            }
        }
        for (id, entity) in cars where !seen.contains(id) {
            entity.removeFromParent()
            cars[id] = nil
        }

        // Follow my car (or the leader when spectating), facing the smoothed camera heading.
        let focus = frame.view.cars.first(where: { $0.id == me }) ?? frame.view.cars.min { $0.place < $1.place }
        let anchor = focus.map(\.position) ?? frame.camera
        let forward = Vec2(angle: frame.cameraHeading)
        let target = Self.world(anchor + forward * Double(Self.lookAhead), y: 4)
        let eye = Self.world(anchor - forward * Double(Self.cameraBack), y: Self.cameraHeight)
        camera.look(at: target, from: eye, relativeTo: nil)
        let speedFraction = Float(min(max((focus?.speed ?? 0) / RacePhysics.params.maxSpeed, 0), 1))
        camera.camera.fieldOfViewInDegrees = Self.baseFOV + Self.speedFOV * speedFraction
    }

    // MARK: Mapping

    static func world(_ p: Vec2, y: Float) -> SIMD3<Float> { SIMD3(Float(p.x), y, Float(p.y)) }

    static func rotation(heading: Double) -> simd_quatf { simd_quatf(angle: Float(-heading), axis: [0, 1, 0]) }

    // MARK: Cars

    private func makeCar(for id: PlayerID) -> Entity {
        let color = players.first(where: { $0.id == id }).map { UIColor(Color(player: $0)) } ?? .gray
        let paint = SimpleMaterial(color: color, roughness: 0.35, isMetallic: false)
        let car = Entity()
        // The model's forward is +x, like a 2D car at heading 0.
        let body = ModelEntity(mesh: .generateBox(width: 26, height: 6, depth: 15, cornerRadius: 2.5), materials: [paint])
        body.position = [0, 5, 0]
        let cabin = ModelEntity(mesh: .generateBox(width: 11, height: 5, depth: 12, cornerRadius: 2),
                                materials: [SimpleMaterial(color: Palette.glass, roughness: 0.1, isMetallic: false)])
        cabin.position = [-1.5, 10, 0]
        let spoiler = ModelEntity(mesh: .generateBox(width: 3, height: 1.2, depth: 15), materials: [paint])
        spoiler.position = [-12, 10, 0]
        car.addChild(body)
        car.addChild(cabin)
        car.addChild(spoiler)
        let wheel = MeshResource.generateBox(width: 7, height: 6, depth: 3, cornerRadius: 1.5)
        let tyre = SimpleMaterial(color: Palette.tyre, roughness: 0.9, isMetallic: false)
        for (x, z) in [(8.0, 7.5), (8.0, -7.5), (-8.0, 7.5), (-8.0, -7.5)] as [(Float, Float)] {
            let w = ModelEntity(mesh: wheel, materials: [tyre])
            w.position = [x, 3, z]
            car.addChild(w)
        }
        root.addChild(car)
        cars[id] = car
        return car
    }

    // MARK: Track

    /// Grass, road, kerbs, centre dashes, start line, barriers at the invisible wall, and trees outside it.
    static func makeTrack(_ track: Track, seed: Int) -> Entity {
        let entity = Entity()
        let points = track.centerline.points
        let n = points.count
        guard n >= 3 else { return entity }
        let rights: [Vec2] = (0..<n).map { i in
            (points[(i + 1) % n] - points[(i - 1 + n) % n]).normalized.perpendicular
        }
        let hw = track.halfWidth
        let wall = hw + RacePhysics.grassWidth

        func add(_ mesh: MeshResource?, _ material: any RealityKit.Material) {
            guard let mesh else { return }
            entity.addChild(ModelEntity(mesh: mesh, materials: [material]))
        }
        func lit(_ c: UIColor, roughness: Float = 0.9) -> SimpleMaterial {
            SimpleMaterial(color: c, roughness: .float(roughness), isMetallic: false)
        }

        // Ground.
        let ground = ModelEntity(mesh: .generatePlane(width: 16000, depth: 16000), materials: [lit(Palette.grass)])
        if let bounds = track.bounds { ground.position = world((bounds.min + bounds.max) * 0.5, y: 0) }
        entity.addChild(ground)

        add(strip(points, rights, from: -hw, to: hw, y: roadY), lit(Palette.asphalt, roughness: 0.75))
        for side in [-1.0, 1.0] {
            let a = side * hw, b = side * (hw + 9)
            add(strip(points, rights, from: a, to: b, y: kerbY, segments: { $0.isMultiple(of: 2) }), lit(Palette.kerbRed))
            add(strip(points, rights, from: a, to: b, y: kerbY, segments: { !$0.isMultiple(of: 2) }), lit(Palette.kerbWhite))
        }
        add(strip(points, rights, from: -2, to: 2, y: paintY, segments: { $0.isMultiple(of: 2) }),
            UnlitMaterial(color: UIColor(white: 1, alpha: 0.8)))

        var barrierMaterial = SimpleMaterial(color: Palette.barrier, roughness: 0.6, isMetallic: false)
        barrierMaterial.faceCulling = .none
        for side in [-1.0, 1.0] {
            add(wallMesh(points, rights, offset: side * wall, height: 9), barrierMaterial)
        }

        entity.addChild(startLine(track))
        addTrees(to: entity, track: track, seed: seed)
        return entity
    }

    /// An upward-facing ribbon between lateral offsets `from` and `to` along the closed centreline, keeping only
    /// the segments `segments` accepts.
    static func strip(_ points: [Vec2], _ rights: [Vec2], from: Double, to: Double, y: Float,
                      segments: (Int) -> Bool = { _ in true }) -> MeshResource? {
        let n = points.count
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for i in 0..<n where segments(i) {
            let j = (i + 1) % n
            let base = UInt32(positions.count)
            positions += [world(points[i] + rights[i] * from, y: y), world(points[i] + rights[i] * to, y: y),
                          world(points[j] + rights[j] * from, y: y), world(points[j] + rights[j] * to, y: y)]
            appendUpward(&indices, positions, base, base + 1, base + 2)
            appendUpward(&indices, positions, base + 1, base + 3, base + 2)
        }
        return mesh(positions, indices, normal: [0, 1, 0])
    }

    /// A vertical fence along lateral offset `offset` (rendered double-sided).
    static func wallMesh(_ points: [Vec2], _ rights: [Vec2], offset: Double, height: Float) -> MeshResource? {
        let n = points.count
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for i in 0..<n {
            let p = points[i] + rights[i] * offset
            positions += [world(p, y: 0), world(p, y: height)]
        }
        for i in 0..<n {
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

    /// Scatters trees beyond the barriers (deterministically per circuit), never on or near any part of the road.
    static func addTrees(to entity: Entity, track: Track, seed: Int) {
        var rng = SplitMix(seed: UInt64(bitPattern: Int64(seed) &+ 1) &* 0x9E37_79B9)
        let trunk = MeshResource.generateCylinder(height: 14, radius: 3)
        let crown = MeshResource.generateCone(height: 34, radius: 14)
        let trunkMaterial = SimpleMaterial(color: Palette.trunk, roughness: 0.9, isMetallic: false)
        let leafMaterial = SimpleMaterial(color: Palette.leaves, roughness: 0.8, isMetallic: false)
        let keepOut = track.halfWidth + RacePhysics.grassWidth + 25
        var distance = 0.0
        while distance < track.length {
            let pose = track.pose(atDistance: distance)
            let right = Vec2(angle: pose.heading).perpendicular
            for side in [-1.0, 1.0] where rng.next() < 0.7 {
                let offset = side * (keepOut + rng.next() * 260)
                let p = pose.position + right * offset + Vec2(angle: pose.heading) * ((rng.next() - 0.5) * 60)
                guard track.closestPoint(to: p).distance > keepOut else { continue }
                let scale = Float(0.8 + rng.next() * 0.6)
                let tree = Entity()
                let t = ModelEntity(mesh: trunk, materials: [trunkMaterial])
                t.position = [0, 7, 0]
                let c = ModelEntity(mesh: crown, materials: [leafMaterial])
                c.position = [0, 14 + 17, 0]
                tree.addChild(t)
                tree.addChild(c)
                tree.position = world(p, y: 0)
                tree.scale = [scale, scale, scale]
                // Dozens of trees sit outside the sun's shadow range anyway; skip them in the shadow pass.
                tree.components.set(DynamicLightShadowComponent(castsShadow: false))
                entity.addChild(tree)
            }
            distance += 70
        }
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

/// Tiny deterministic generator for scenery placement (the same trees on every phone, every race).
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
