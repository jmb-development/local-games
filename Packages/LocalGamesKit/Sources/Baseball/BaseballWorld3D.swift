#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The tabletop diamond in RealityKit, drawn every display frame from `BaseballClient` (the latest view plus this
/// phone's arrival times): a gingham tablecloth, a placemat outfield, a cutting-board infield, bottle-cap bases, a
/// cookie mound and a fence of mugs. Fielders and runners are little pepper-shaker figures in team colours; the
/// batter swings a wooden spoon at a cherry tomato.
///
/// Camera: behind the plate for the pitch and swing (the strike zone big in the middle), then a high, wide view
/// that follows the ball while it is in play.
///
/// World mapping: field coordinates (home at the origin, +y out to centre field) sit at `(x, height, -y)`, so the
/// camera looks down -z toward the outfield. The strike zone is at z = 0, centred `zoneY` above the table.
struct BaseballWorld3DView: View {
    let client: BaseballClient
    let clock: SystemClock
    let players: [PlayerInfo]
    @State private var scene = SpoonBallScene()

    var body: some View {
        let scene = self.scene, client = self.client, clock = self.clock
        RealityView { [scene] content in
            content.camera = .virtual
            scene.setUp()
            content.add(scene.root)
            scene.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak scene] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated {
                    guard let scene else { return }
                    scene.update(client: client, now: clock.now(), delta: delta)
                }
            }
        } update: { _ in
            scene.players = players
        }
        .background(SpoonBallScene.Palette.backdrop)
    }
}

/// Owns the entities and moves them each frame.
@MainActor
final class SpoonBallScene {
    enum Palette {
        static let backdrop = Color(red: 0.98, green: 0.95, blue: 0.88)
        static let cloth = UIColor(red: 0.99, green: 0.96, blue: 0.9, alpha: 1)
        static let gingham = UIColor(red: 0.9, green: 0.25, blue: 0.25, alpha: 1)
        static let placemat = UIColor(red: 0.55, green: 0.78, blue: 0.5, alpha: 1)
        static let board = UIColor(red: 0.84, green: 0.64, blue: 0.42, alpha: 1)
        static let cookie = UIColor(red: 0.85, green: 0.62, blue: 0.3, alpha: 1)
        static let chip = UIColor(red: 0.33, green: 0.2, blue: 0.12, alpha: 1)
        static let cap = UIColor(white: 0.97, alpha: 1)
        static let cracker = UIColor(red: 0.95, green: 0.82, blue: 0.55, alpha: 1)
        static let chalk = UIColor(white: 1, alpha: 1)
        static let tomato = UIColor(red: 0.92, green: 0.12, blue: 0.1, alpha: 1)
        static let stem = UIColor(red: 0.2, green: 0.6, blue: 0.2, alpha: 1)
        static let spoon = UIColor(red: 0.76, green: 0.52, blue: 0.3, alpha: 1)
        static let zone = UIColor(white: 1, alpha: 1)
        static let target = UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1)
        static let shadow = UIColor(white: 0, alpha: 1)
        static let mugs: [UIColor] = [
            UIColor(red: 0.98, green: 0.78, blue: 0.35, alpha: 1), UIColor(red: 0.45, green: 0.7, blue: 0.95, alpha: 1),
            UIColor(red: 0.98, green: 0.6, blue: 0.7, alpha: 1), UIColor(white: 0.96, alpha: 1),
        ]
        static func team(_ index: Int) -> UIColor {
            index == 0 ? UIColor(red: 0.96, green: 0.42, blue: 0.22, alpha: 1)
                : UIColor(red: 0.2, green: 0.62, blue: 0.4, alpha: 1)
        }
    }

    /// Strike zone: centre height above the table and world units per zone unit.
    static let zoneY: Float = 3.2
    static let zoneScale: Float = 1.2
    /// Where the pitcher lets go (z) and where the catcher's mitt is.
    static let releaseZ: Float = -18
    static let mittZ: Float = 3.2
    /// Batter's hands (the spoon's pivot) and body.
    static let pivot = SIMD3<Float>(-3.0, 0, 0.4)
    static let spoonReach: Float = 3.0
    /// Seconds a swing takes.
    static let swingSeconds = 0.26

    private(set) lazy var root = Entity()
    var players: [PlayerInfo] = [] {
        didSet { if players != oldValue { badgeLooks = [:] } }
    }
    var subscription: EventSubscription?

    private lazy var camera = PerspectiveCamera()
    private var isSetUp = false
    private var camEye = SIMD3<Float>(0, 4.8, 9)
    private var camTarget = SIMD3<Float>(0, 3.3, -18)

    private var fielders: [Entity] = []
    private var fielderPaint: [ModelEntity] = []
    private var fieldingTeam = -1
    private var runners: [Entity] = []
    private var runnerPaint: [ModelEntity] = []
    private var battingTeam = -1
    private lazy var batter = Entity()
    private var batterPaint: ModelEntity?
    private lazy var spoonPivot = Entity()
    private lazy var ball = Entity()
    private lazy var shadow = ModelEntity()
    private lazy var zoneFrame = Entity()
    private lazy var target = ModelEntity()
    private lazy var burst = ModelEntity()
    /// Avatar signs over the batter and the pitcher.
    private lazy var batterBadge = ModelEntity()
    private lazy var pitcherBadge = ModelEntity()
    private var badgeLooks: [ObjectIdentifier: PlayerID] = [:]

    init() {}

    deinit { subscription?.cancel() }

    // MARK: Set-up

    func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        camera.camera.near = 0.5
        camera.camera.far = 2000
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = 42
        root.addChild(camera)

        let sun = DirectionalLight()
        sun.light.intensity = 3800
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 260, depthBias: 1.5)
        sun.look(at: [0, 0, -40], from: [60, 160, 60], relativeTo: nil)
        root.addChild(sun)

        root.addChild(Self.makeTable())
        makeFigures()
        makeBall()
        makeZone()
    }

    private static func material(_ color: UIColor, roughness: Float = 0.6) -> SimpleMaterial {
        SimpleMaterial(color: color, roughness: .float(roughness), isMetallic: false)
    }

    /// Tablecloth, placemat, foul lines, cutting board, bases, cookie mound and the mug fence (static).
    private static func makeTable() -> Entity {
        let table = Entity()
        func add(_ mesh: MeshResource, _ color: UIColor, at position: SIMD3<Float>, yaw: Float = 0,
                 roughness: Float = 0.7, opacity: Float? = nil) {
            let e = ModelEntity(mesh: mesh, materials: [material(color, roughness: roughness)])
            e.position = position
            if yaw != 0 { e.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
            if let opacity { e.components.set(OpacityComponent(opacity: opacity)) }
            table.addChild(e)
        }
        // Gingham: a cream cloth with soft red stripes both ways.
        add(.generateBox(width: 700, height: 0.2, depth: 700), Palette.cloth, at: [0, -0.2, -60], roughness: 0.95)
        let stripe = MeshResource.generateBox(width: 700, height: 0.05, depth: 11)
        for i in -14...14 {
            let offset = Float(i) * 24
            add(stripe, Palette.gingham, at: [0, -0.06, -60 + offset], opacity: 0.22)
            add(stripe, Palette.gingham, at: [offset, -0.05, -60], yaw: .pi / 2, opacity: 0.22)
        }
        // Placemat outfield.
        add(.generateBox(width: 176, height: 0.3, depth: 132, cornerRadius: 0.15), Palette.placemat,
            at: [0, 0.05, -44], roughness: 0.9)
        // Foul lines.
        let lineLength = Float(Baseball.fenceDistance)
        for side in [-1, 1] as [Float] {
            let line = ModelEntity(mesh: .generateBox(width: 0.35, height: 0.05, depth: lineLength),
                                   materials: [UnlitMaterial(color: Palette.chalk)])
            let angle = side * .pi / 4
            line.orientation = simd_quatf(angle: -angle, axis: [0, 1, 0])
            line.position = [sin(angle) * lineLength / 2, 0.24, -cos(angle) * lineLength / 2]
            table.addChild(line)
        }
        // Cutting-board infield, turned to a diamond.
        let second = Baseball.basePosition(2)
        add(.generateBox(width: 30, height: 0.4, depth: 30, cornerRadius: 0.2), Palette.board,
            at: [0, 0.2, -Float(second.y / 2)], yaw: .pi / 4, roughness: 0.8)
        // Bottle-cap bases and a cracker for home plate.
        for base in 1...3 {
            let p = Baseball.basePosition(base)
            add(.generateCylinder(height: 0.6, radius: 1.5), Palette.cap, at: [Float(p.x), 0.6, -Float(p.y)],
                roughness: 0.3)
        }
        add(.generateBox(width: 2.2, height: 0.3, depth: 2.2, cornerRadius: 0.1), Palette.cracker, at: [0, 0.5, 0])
        // Cookie mound with chocolate chips.
        let mound = Baseball.fielderHomes[0]
        add(.generateCylinder(height: 0.7, radius: 3.4), Palette.cookie, at: [0, 0.6, -Float(mound.y)])
        let chip = MeshResource.generateSphere(radius: 0.35)
        for (dx, dz) in [(1.6, 0.8), (-1.2, 1.5), (0.3, -1.8), (-1.9, -0.6), (1.1, -0.9)] as [(Float, Float)] {
            add(chip, Palette.chip, at: [dx, 0.95, -Float(mound.y) + dz])
        }
        // A fence of mugs.
        let mug = MeshResource.generateCylinder(height: 7, radius: 3.2)
        let handle = MeshResource.generateBox(width: 0.8, height: 3.6, depth: 2.2, cornerRadius: 0.4)
        var k = 0
        for degrees in stride(from: -45.0, through: 45.0, by: 6.0) {
            let p = Baseball.polar(Baseball.fenceDistance + 3.5, degrees)
            let color = Palette.mugs[k % Palette.mugs.count]
            add(mug, color, at: [Float(p.x), 3.5, -Float(p.y)], roughness: 0.25)
            let out = Baseball.polar(Baseball.fenceDistance + 7, degrees)
            add(handle, color, at: [Float(out.x), 3.8, -Float(out.y)], yaw: Float(-degrees * .pi / 180),
                roughness: 0.25)
            k += 1
        }
        return table
    }

    /// A pepper-shaker figure: body, round head and a little cap, in `color`. Returns the root and the painted body.
    private static func figure(_ color: UIColor) -> (Entity, ModelEntity) {
        let e = Entity()
        let body = ModelEntity(mesh: .generateBox(width: 2.4, height: 3.6, depth: 2.4, cornerRadius: 1.1),
                               materials: [material(color, roughness: 0.4)])
        body.position = [0, 1.8, 0]
        let head = ModelEntity(mesh: .generateSphere(radius: 1.15), materials: [material(Palette.cap, roughness: 0.4)])
        head.position = [0, 4.3, 0]
        let cap = ModelEntity(mesh: .generateCylinder(height: 0.5, radius: 0.9), materials: [material(color, roughness: 0.4)])
        cap.position = [0, 5.35, 0]
        e.addChild(body)
        e.addChild(head)
        e.addChild(cap)
        return (e, body)
    }

    private func makeFigures() {
        for home in Baseball.fielderHomes {
            let (f, paint) = Self.figure(Palette.team(1))
            f.position = Self.world(home, 0.3)
            root.addChild(f)
            fielders.append(f)
            fielderPaint.append(paint)
        }
        for _ in 0..<4 {
            let (r, paint) = Self.figure(Palette.team(0))
            r.isEnabled = false
            root.addChild(r)
            runners.append(r)
            runnerPaint.append(paint)
        }
        let (b, paint) = Self.figure(Palette.team(0))
        b.position = [-4.2, 0.3, 0.6]
        root.addChild(b)
        batter = b
        batterPaint = paint

        // The wooden spoon: handle along +x from the hands, bowl at the end.
        spoonPivot.position = Self.pivot
        let wood = Self.material(Palette.spoon, roughness: 0.55)
        let handle = ModelEntity(mesh: .generateBox(width: 2.4, height: 0.24, depth: 0.3, cornerRadius: 0.1),
                                 materials: [wood])
        handle.position = [1.2, 0, 0]
        let bowl = ModelEntity(mesh: .generateSphere(radius: 0.75), materials: [wood])
        bowl.position = [Self.spoonReach, 0, 0]
        bowl.scale = [1.05, 0.35, 0.8]
        spoonPivot.addChild(handle)
        spoonPivot.addChild(bowl)
        root.addChild(spoonPivot)

        for badge in [batterBadge, pitcherBadge] {
            badge.model = ModelComponent(mesh: Self.badgeMesh, materials: [UnlitMaterial(color: .clear)])
            badge.components.set(BillboardComponent())
            badge.isEnabled = false
            root.addChild(badge)
        }
    }

    private func makeBall() {
        let tomato = ModelEntity(mesh: .generateSphere(radius: 0.38),
                                 materials: [SimpleMaterial(color: Palette.tomato, roughness: 0.15, isMetallic: false)])
        let stem = ModelEntity(mesh: .generateCone(height: 0.22, radius: 0.16), materials: [Self.material(Palette.stem)])
        stem.position = [0, 0.4, 0]
        ball.addChild(tomato)
        ball.addChild(stem)
        root.addChild(ball)

        shadow = ModelEntity(mesh: .generateCylinder(height: 0.02, radius: 0.45), materials: [UnlitMaterial(color: Palette.shadow)])
        shadow.components.set(OpacityComponent(opacity: 0.3))
        root.addChild(shadow)

        burst = ModelEntity(mesh: .generateSphere(radius: 1), materials: [UnlitMaterial(color: Palette.target)])
        burst.isEnabled = false
        root.addChild(burst)
    }

    /// The strike-zone outline at the plate and the pitcher's target ring.
    private func makeZone() {
        let half = Self.zoneScale * 1.0
        let bar: Float = 0.06
        let unlit = UnlitMaterial(color: Palette.zone)
        for (w, h, x, y) in [(2 * half, bar, 0, half), (2 * half, bar, 0, -half), (bar, 2 * half, half, 0),
                             (bar, 2 * half, -half, 0)] as [(Float, Float, Float, Float)] {
            let e = ModelEntity(mesh: .generateBox(width: w + bar, height: h + bar, depth: bar), materials: [unlit])
            e.position = [x, y, 0]
            zoneFrame.addChild(e)
        }
        zoneFrame.position = [0, Self.zoneY, 0]
        zoneFrame.components.set(OpacityComponent(opacity: 0.55))
        root.addChild(zoneFrame)

        target = ModelEntity(mesh: .generateCylinder(height: 0.04, radius: 0.32), materials: [UnlitMaterial(color: Palette.target)])
        target.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])   // face the camera
        target.components.set(OpacityComponent(opacity: 0.85))
        target.isEnabled = false
        root.addChild(target)
    }

    // MARK: Per frame

    func update(client: BaseballClient, now: Double, delta: Double) {
        guard let view = client.view else { return }
        let battingSide = view.battingTeam, fieldingSide = view.pitchingTeam
        if fieldingTeam != fieldingSide {
            fieldingTeam = fieldingSide
            for paint in fielderPaint { paint.model?.materials = [Self.material(Palette.team(fieldingSide), roughness: 0.4)] }
        }
        if battingTeam != battingSide {
            battingTeam = battingSide
            let m = Self.material(Palette.team(battingSide), roughness: 0.4)
            for paint in runnerPaint { paint.model?.materials = [m] }
            batterPaint?.model?.materials = [m]
        }

        let hit = view.phase == .play ? view.hit : nil
        let playTime = client.playTime(at: now)
        for (i, f) in fielders.enumerated() {
            let p = Baseball.fielderPosition(i, hit: hit, at: playTime)
            f.position = Self.world(p, 0.3)
            // Face the plate at rest, the ball while chasing it.
            let look = hit.map { Baseball.ballInPlay($0, at: playTime).position } ?? .zero
            let d = look - p
            if d.length > 0.5 { f.orientation = simd_quatf(angle: Float(atan2(d.x, d.y)), axis: [0, 1, 0]) }
        }

        // Runners: on their bases, or running the play out.
        var used = 0
        if let hit {
            Self.setEnabled(batter, false)
            for start in 0..<4 {
                let end = hit.runners[start]
                guard end >= 0 else { continue }
                let (s, out) = Baseball.runner(start: start, end: end, hit: hit, at: playTime)
                let r = runners[used]
                used += 1
                Self.setEnabled(r, !out && s < 4)
                r.position = Self.world(Baseball.basePath(s), 0.3)
            }
        } else {
            Self.setEnabled(batter, view.phase == .aim || view.phase == .pitch || view.phase == .play)
            for base in 1...3 where view.hasRunner(on: base) {
                let r = runners[used]
                used += 1
                Self.setEnabled(r, true)
                // A step off the bag toward the next one.
                r.position = Self.world(Baseball.basePath(Double(base) + 0.08), 0.3)
            }
        }
        for i in used..<runners.count { Self.setEnabled(runners[i], false) }

        updateSpoon(client: client, view: view, hit: hit, now: now, playTime: playTime)
        let ballPosition = updateBall(client: client, view: view, hit: hit, now: now, playTime: playTime)
        updateZone(client: client, view: view, now: now)
        updateBadges(view: view, me: client.me)
        updateCamera(view: view, hit: hit, ball: ballPosition, playTime: playTime, delta: delta)
    }

    private func updateSpoon(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                             now: Double, playTime: Double) {
        let mine = view.batter == client.me
        Self.setEnabled(spoonPivot, hit == nil && view.phase != .switchSides && view.phase != .over)
        let height: Double
        var progress: Double?
        if mine {
            height = client.mySwing?.height ?? client.batHeight
            // The swipe's moment is the contact moment, so the spoon is already crossing the plate then.
            if let at = client.mySwingAt { progress = 0.42 + (now - at) / Self.swingSeconds }
        } else {
            height = view.phase == .play ? view.swing?.height ?? 0 : 0
            if view.phase == .play, view.swing != nil { progress = 0.42 + playTime / Self.swingSeconds }
        }
        spoonPivot.position.y = Self.zoneY + Float(height) * Self.zoneScale
        // Cocked back and up over the shoulder at rest; level as it crosses the plate; up again on the follow-through.
        let yaw: Float, tilt: Float
        if let progress {
            let p = Float(min(max(progress, 0), 1))
            yaw = -.pi / 2 + p * .pi * 1.2
            tilt = p < 0.45 ? 0.9 * (1 - p / 0.45) : 0.7 * (p - 0.45) / 0.55
        } else {
            yaw = -.pi / 2 + 0.3
            tilt = 0.9
        }
        spoonPivot.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: tilt, axis: [0, 0, 1])
    }

    /// Places the tomato (and its shadow and the contact burst); returns its world position.
    private func updateBall(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                            now: Double, playTime: Double) -> SIMD3<Float> {
        var position = SIMD3<Float>(0, 0, 0)
        var visible = true
        switch view.phase {
        case .aim:
            position = Self.pitchWorld(Baseball.PitchPoint(x: Baseball.releasePoint.x, y: Baseball.releasePoint.y,
                                                           depth: 0, released: false))
        case .pitch:
            if let pitch = view.pitch {
                var point = Baseball.pitchPoint(pitch, at: client.pitchTime(at: now))
                // My contact: the ball stops on the spoon until the play arrives.
                if client.myContact != nil, point.depth >= 1 { point.depth = 1 }
                position = Self.pitchWorld(point)
            }
        case .play:
            if let hit {
                let (p, h) = Baseball.ballInPlay(hit, at: playTime)
                position = Self.world(p, Float(h) + 0.4)
            } else if let pitch = view.pitch {
                if view.call == .foul {
                    // Popped back over the catcher.
                    let t = Float(playTime)
                    let side: Float = (view.swing?.time ?? pitch.plateTime) < pitch.plateTime ? -1 : 1
                    position = [Float(pitch.x) * Self.zoneScale + side * 6 * t,
                                Self.zoneY + 9 * t - 6 * t * t, 14 * t]
                } else {
                    // Into the mitt.
                    let t = min(1, Float(playTime) / 0.25)
                    let plate = Self.pitchWorld(Baseball.PitchPoint(x: pitch.x, y: pitch.y, depth: 1, released: true))
                    position = plate + (SIMD3<Float>(plate.x * 0.6, Self.zoneY - 0.4, Self.mittZ) - plate) * t
                }
            } else {
                visible = false
            }
        case .switchSides, .over:
            visible = false
        }
        Self.setEnabled(ball, visible)
        Self.setEnabled(shadow, visible)
        if visible {
            ball.position = position
            shadow.position = [position.x, 0.32, position.z]
            let s = max(0.4, 1.4 - position.y / 20)
            shadow.scale = [s, 1, s]
        }

        // Contact burst: at once on my phone, when the play arrives on everyone else's.
        var burstAge: Double?
        if view.phase == .pitch, client.myContact != nil, let at = client.mySwingAt {
            burstAge = now - at
        } else if view.phase == .play, view.contact != nil, view.batter != client.me {
            burstAge = playTime
        } else if view.phase == .play, view.contact != nil, let at = client.mySwingAt {
            burstAge = now - at
        }
        if let age = burstAge, age >= 0, age < 0.35 {
            Self.setEnabled(burst, true)
            let quality = Float(view.contact ?? Int((client.myContact?.quality ?? 0.5) * 100)) / 100
            let r = Float(age / 0.35) * (1.2 + 1.8 * quality)
            burst.scale = [r, r, r]
            burst.position = [Float(view.pitch?.x ?? 0) * Self.zoneScale, Self.zoneY + Float(view.pitch?.y ?? 0) * Self.zoneScale, 0]
            burst.components.set(OpacityComponent(opacity: 0.8 * (1 - Float(age / 0.35))))
        } else {
            Self.setEnabled(burst, false)
        }
        return visible ? position : [0, 0, -30]
    }

    private func updateZone(client: BaseballClient, view: Baseball.PublicView, now: Double) {
        Self.setEnabled(zoneFrame, view.phase == .aim || view.phase == .pitch)
        // The pitcher sees their target; everyone sees where it was aimed once the call is in.
        var aim: Vec2?
        if view.phase == .aim, view.pitcher == client.me { aim = client.aimTarget }
        if view.phase == .play, view.hit == nil, let pitch = view.pitch { aim = Vec2(pitch.aimX, pitch.aimY) }
        Self.setEnabled(target, aim != nil)
        if let aim {
            target.position = [Float(aim.x) * Self.zoneScale, Self.zoneY + Float(aim.y) * Self.zoneScale, 0.05]
        }
    }

    // MARK: Camera

    private func updateCamera(view: Baseball.PublicView, hit: Baseball.HitRecord?, ball: SIMD3<Float>,
                              playTime: Double, delta: Double) {
        var eye: SIMD3<Float>, look: SIMD3<Float>, fov: Float
        switch view.phase {
        case .aim, .pitch:
            eye = [0, 4.7, 9]
            look = [0, 3.3, -18]
            fov = 40
        case .play:
            if hit != nil {
                // Wide, high behind home, leaning toward the ball.
                let lean = SIMD3<Float>(ball.x * 0.5, 0, min(ball.z, 0) * 0.55)
                eye = SIMD3<Float>(0, 48, 34) + lean * 0.6
                look = SIMD3<Float>(0, 0, -34) + lean
                fov = 50
            } else {
                eye = [0, 4.7, 9]
                look = [0, 3.3, -18]
                fov = 40
            }
        case .switchSides, .over:
            eye = [-30, 40, 30]
            look = [0, 0, -36]
            fov = 50
        }
        let k = Float(1 - exp(-delta * (hit != nil ? 3.2 : 5)))
        camEye += (eye - camEye) * k
        camTarget += (look - camTarget) * k
        camera.camera.fieldOfViewInDegrees += (fov - camera.camera.fieldOfViewInDegrees) * k
        camera.look(at: camTarget, from: camEye, relativeTo: nil)
    }

    // MARK: Signs

    private static let badgeMesh = MeshResource.generatePlane(width: 5.6, height: 4)

    private func updateBadges(view: Baseball.PublicView, me: PlayerID) {
        let showBatter = view.batter != nil && view.batter != me && (view.phase == .aim || view.phase == .pitch)
        let showPitcher = view.pitcher != nil && view.pitcher != me && view.phase != .over
        Self.setEnabled(batterBadge, showBatter)
        Self.setEnabled(pitcherBadge, showPitcher)
        if showBatter, let id = view.batter { setBadge(batterBadge, to: id) }
        if showPitcher, let id = view.pitcher { setBadge(pitcherBadge, to: id) }
        batterBadge.position = [-4.2, 9.2, 0.6]
        let mound = Baseball.fielderHomes[0]
        pitcherBadge.position = [0, 9.5, -Float(mound.y)]
    }

    private func setBadge(_ badge: ModelEntity, to id: PlayerID) {
        let key = ObjectIdentifier(badge)
        guard badgeLooks[key] != id, let player = players.first(where: { $0.id == id }),
              let texture = Self.badgeTexture(player) else { return }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        badge.model?.materials = [material]
        badgeLooks[key] = id
    }

    /// The player's avatar over their name in a pill of their colour, drawn once per player.
    private static func badgeTexture(_ player: PlayerInfo) -> TextureResource? {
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
                .background(Capsule().fill(Color(buttonPaletteIndex: player.colorIndex)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.9), lineWidth: 2))
                .frame(maxWidth: 196)
        }
        .frame(width: 204, height: 144)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        return try? TextureResource(image: image, options: .init(semantic: .color))
    }

    // MARK: Mapping

    static func world(_ p: Vec2, _ height: Float) -> SIMD3<Float> { SIMD3(Float(p.x), height, -Float(p.y)) }

    /// A pitch point (zone units, depth 0 at the hand ... 1 at the plate) in the world.
    static func pitchWorld(_ point: Baseball.PitchPoint) -> SIMD3<Float> {
        SIMD3(Float(point.x) * zoneScale, zoneY + Float(point.y) * zoneScale, releaseZ * (1 - Float(point.depth)))
    }

    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }
}
#endif
