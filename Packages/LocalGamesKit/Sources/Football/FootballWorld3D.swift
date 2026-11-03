#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The board as a 3D scene seen by a broadcast camera on the near sideline that slides along with the ball (and
/// leans in during slow motion), drawn from `FootballFrame`s every rendered frame.
///
/// World mapping (as in Racing's `RaceWorld3D`): a 2D point `(x, y)` sits at `(x, height, y)` in 3D, so the 2D
/// +y side (toward the camera) is RealityKit's +z, and a 2D facing `h` is a rotation of `-h` about +Y.
struct FootballWorld3DView: View {
    let client: FootballClient
    let clock: SystemClock
    let me: PlayerID
    let players: [PlayerInfo]
    /// `Football3DScene.init` is trivial: this default is re-evaluated on every parent update; the real set-up
    /// happens once, in the make closure.
    @State private var scene = Football3DScene()

    var body: some View {
        let scene = self.scene, client = self.client, clock = self.clock
        RealityView { [scene] content in
            content.camera = .virtual
            scene.setUp()
            content.add(scene.root)
            // Weak: the scene owns the subscription. Driven by RealityKit's own render loop.
            scene.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak scene] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated {
                    guard let scene else { return }
                    scene.update(frame: client.frame(at: clock.now()), delta: delta)
                }
            }
        } update: { _ in
            scene.me = me
            scene.players = players
        }
        .background(FootballColors.backdrop)
    }
}

/// Owns the RealityKit entities and moves them every rendered frame.
@MainActor
final class Football3DScene {
    enum Palette {
        static let table = UIColor(red: 0.84, green: 0.89, blue: 0.97, alpha: 1)
        static let tableCheck = UIColor(red: 0.74, green: 0.82, blue: 0.95, alpha: 1)
        static let board = UIColor(red: 0.93, green: 0.8, blue: 0.6, alpha: 1)
        static let boardEdge = UIColor(red: 0.78, green: 0.6, blue: 0.4, alpha: 1)
        static let line = UIColor(white: 1, alpha: 1)
        static let coffee = UIColor(red: 0.3, green: 0.18, blue: 0.1, alpha: 1)
        static let tomato = UIColor(red: 0.92, green: 0.2, blue: 0.14, alpha: 1)
        static let stem = UIColor(red: 0.3, green: 0.68, blue: 0.24, alpha: 1)
        static let head = UIColor(red: 0.98, green: 0.88, blue: 0.74, alpha: 1)
        static let teams = [UIColor(red: 0.3, green: 0.8, blue: 0.66, alpha: 1), UIColor(red: 0.97, green: 0.74, blue: 0.16, alpha: 1)]
        static let teamsDeep = [UIColor(red: 0.1, green: 0.55, blue: 0.45, alpha: 1), UIColor(red: 0.78, green: 0.52, blue: 0, alpha: 1)]
        static let dizzy = UIColor(red: 1, green: 0.9, blue: 0.2, alpha: 1)
    }

    // Camera: on the +y sideline, high, looking across the board; slides along x with the ball.
    static let cameraHeight: Float = 280
    static let cameraBack: Float = 430
    static let baseFOV: Float = 54
    static let slowFOV: Float = 44
    /// Furthest the camera slides from the middle.
    static let cameraTravel: Double = 95

    private(set) lazy var root = Entity()
    var me: PlayerID? {
        didSet { if me != oldValue { refreshBadges() } }
    }
    var players: [PlayerInfo] = [] {
        didSet { if players != oldValue { refreshBadges() } }
    }
    var subscription: EventSubscription?

    private lazy var camera = PerspectiveCamera()
    private var isSetUp = false
    private var figures: [FigureRig] = []
    // Lazy, like `camera`, so a throwaway scene allocates no entities.
    private lazy var ball = Entity()
    private lazy var ballSpin = Entity()
    private lazy var ballShadow = ModelEntity()
    private lazy var aimMarker = ModelEntity()
    private var cameraX: Double = 0
    private var fov: Float = Football3DScene.baseFOV
    private var time: Double = 0
    private var lastBall: Vec2?

    /// One figurine and its decorations.
    private struct FigureRig {
        let root: Entity
        /// Leans for lunges and wobbles when dizzy (purely visual).
        let body: Entity
        /// A disc on the board in the controlling player's colour.
        let ring: ModelEntity
        /// The "this is you" marker floating over my figurine.
        let marker: ModelEntity
        let stars: Entity
        var badge: ModelEntity?
        var badgeFor: PlayerID?
        var ringFor: PlayerID?
    }

    init() {}

    deinit {
        subscription?.cancel()
    }

    func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        camera.camera.near = 5
        camera.camera.far = 6000
        camera.camera.fieldOfViewOrientation = .horizontal
        camera.camera.fieldOfViewInDegrees = Self.baseFOV
        root.addChild(camera)

        let sun = DirectionalLight()
        sun.light.intensity = 3800
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 900, depthBias: 2)
        sun.look(at: .zero, from: [-160, 700, 320], relativeTo: nil)
        root.addChild(sun)

        root.addChild(Self.makeTable())
        root.addChild(Self.makeBoard())
        for team in 0...1 { root.addChild(Self.makeMug(defendedBy: team)) }
        root.addChild(Self.makeProps())

        for f in 0..<4 {
            let rig = makeFigure(team: Football.team(ofFigure: f))
            root.addChild(rig.root)
            figures.append(rig)
        }

        // The cherry tomato and its shadow.
        let tomato = ModelEntity(mesh: .generateSphere(radius: Float(Football.ballRadius)),
                                 materials: [SimpleMaterial(color: Palette.tomato, roughness: 0.25, isMetallic: false)])
        let stem = ModelEntity(mesh: .generateBox(width: 2, height: 5, depth: 2, cornerRadius: 0.8),
                               materials: [SimpleMaterial(color: Palette.stem, roughness: 0.7, isMetallic: false)])
        stem.position = [0, Float(Football.ballRadius) + 1.5, 0]
        let leaf = ModelEntity(mesh: .generateBox(width: 8, height: 0.8, depth: 3, cornerRadius: 0.4),
                               materials: [SimpleMaterial(color: Palette.stem, roughness: 0.7, isMetallic: false)])
        leaf.position = [0, Float(Football.ballRadius) - 0.2, 0]
        ballSpin.addChild(tomato)
        ballSpin.addChild(stem)
        ballSpin.addChild(leaf)
        ball.addChild(ballSpin)
        root.addChild(ball)
        ballShadow = ModelEntity(mesh: .generateCylinder(height: 0.2, radius: Float(Football.ballRadius)),
                                 materials: [UnlitMaterial(color: .black)])
        ballShadow.components.set(OpacityComponent(opacity: 0.25))
        ballShadow.components.set(DynamicLightShadowComponent(castsShadow: false))
        root.addChild(ballShadow)

        // Where a charging shot is aimed, drawn on the mug's mouth.
        aimMarker = ModelEntity(mesh: .generateCylinder(height: 1, radius: 7), materials: [UnlitMaterial(color: .white)])
        aimMarker.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])   // facing along x
        aimMarker.components.set(DynamicLightShadowComponent(castsShadow: false))
        aimMarker.isEnabled = false
        root.addChild(aimMarker)
    }

    // MARK: Per frame

    func update(frame: FootballFrame?, delta: Double) {
        guard let frame else { return }
        let view = frame.view
        time += delta

        for (f, rig) in figures.enumerated() where f < view.figures.count {
            let fig = view.figures[f]
            rig.root.position = Self.world(fig.position, y: 0)
            rig.root.orientation = Self.rotation(heading: fig.facing)
            var lean: Float = 0
            if fig.isLunging { lean = 0.55 }
            if fig.isAiming { lean = -0.15 }
            let speed = Float(min(fig.velocity.length / 230, 1))
            let bob = fig.isBusy ? 0 : abs(sin(Float(time) * 14)) * 2.2 * speed
            var wobble: Float = 0
            if fig.isStunned { wobble = sin(Float(time) * 12) * 0.25 }
            rig.body.position = [0, bob, 0]
            rig.body.orientation = simd_quatf(angle: -lean, axis: [0, 0, 1]) * simd_quatf(angle: wobble, axis: [1, 0, 0])
            Self.setEnabled(rig.stars, fig.isStunned)
            if fig.isStunned { rig.stars.orientation = simd_quatf(angle: Float(time * 5), axis: [0, 1, 0]) }
            dressController(f, controller: fig.controller)
        }

        // Ball: height, roll and shadow.
        let b = view.ball
        let p = b.position
        ball.position = Self.world(p, y: Float(b.z + Football.ballRadius))
        if let last = lastBall {
            let step = p - last
            let d = step.length
            if d > 0.01, d < 80 {
                let axis = SIMD3<Float>(Float(step.y), 0, Float(-step.x)) / Float(d)
                ballSpin.orientation = simd_quatf(angle: Float(d / Football.ballRadius), axis: axis) * ballSpin.orientation
            }
        }
        lastBall = p
        ballShadow.position = Self.world(p, y: 0.3)
        let lift = Float(min(b.z / 80, 1))
        ballShadow.scale = [1 + lift, 1, 1 + lift]

        // The aim marker while someone charges a shot.
        if let aim = view.aim, aim.figure < view.figures.count {
            let target = FootballSimulation.shotTarget(team: Football.team(ofFigure: aim.figure), u: aim.u, v: aim.v)
            let sign: Double = target.point.x > 0 ? 1 : -1
            aimMarker.position = Self.world(Vec2(target.point.x - sign * 2, target.point.y),
                                            y: Float(target.z + Football.ballRadius))
            let pulse = 1 + 0.15 * Float(sin(time * 10))
            aimMarker.scale = [1, pulse, pulse]
            Self.setEnabled(aimMarker, true)
        } else {
            Self.setEnabled(aimMarker, false)
        }

        // Camera: follow the ball along the board (ease), lean in a little during slow motion.
        let wanted = min(max(p.x * 0.8, -Self.cameraTravel), Self.cameraTravel)
        cameraX += (wanted - cameraX) * (1 - exp(-2.8 * delta))
        let slow = view.scale < 0.9
        let targetFOV = slow ? Self.slowFOV : Self.baseFOV
        fov += (targetFOV - fov) * Float(1 - exp(-6 * delta))
        camera.camera.fieldOfViewInDegrees = fov
        let focusZ = Float(min(max(p.y * 0.25, -40), 40))
        let eye = SIMD3<Float>(Float(cameraX), Self.cameraHeight, Float(Football.halfWidth) + Self.cameraBack)
        let target = SIMD3<Float>(Float(cameraX), 0, focusZ - 10)
        camera.look(at: target, from: eye, relativeTo: nil)
    }

    // MARK: Mapping

    static func world(_ p: Vec2, y: Float) -> SIMD3<Float> { SIMD3(Float(p.x), y, Float(p.y)) }

    static func rotation(heading: Double) -> simd_quatf { simd_quatf(angle: Float(-heading), axis: [0, 1, 0]) }

    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }

    static func lit(_ c: UIColor, roughness: Float = 0.7) -> SimpleMaterial {
        SimpleMaterial(color: c, roughness: .float(roughness), isMetallic: false)
    }

    // MARK: Figurines

    private func makeFigure(team: Int) -> FigureRig {
        let root = Entity()
        let body = Entity()
        root.addChild(body)
        let paint = Self.lit(Palette.teams[team], roughness: 0.45)
        let deep = Self.lit(Palette.teamsDeep[team], roughness: 0.5)
        let base = ModelEntity(mesh: .generateCylinder(height: 4, radius: 14), materials: [deep])
        base.position = [0, 2, 0]
        let torso = ModelEntity(mesh: .generateCylinder(height: 22, radius: 10), materials: [paint])
        torso.position = [0, 15, 0]
        let shoulders = ModelEntity(mesh: .generateSphere(radius: 10), materials: [paint])
        shoulders.position = [0, 26, 0]
        let head = ModelEntity(mesh: .generateSphere(radius: 9), materials: [Self.lit(Palette.head, roughness: 0.6)])
        head.position = [0, 38, 0]
        let nose = ModelEntity(mesh: .generateSphere(radius: 2.6), materials: [Self.lit(Palette.head, roughness: 0.6)])
        nose.position = [9, 38, 0]   // forward is +x, like a 2D facing of 0
        let eyeMaterial = UnlitMaterial(color: .black)
        for z in [-3.5, 3.5] as [Float] {
            let eye = ModelEntity(mesh: .generateSphere(radius: 1.4), materials: [eyeMaterial])
            eye.position = [7.6, 40.5, z]
            body.addChild(eye)
        }
        let cap = ModelEntity(mesh: .generateCylinder(height: 4, radius: 8.5), materials: [deep])
        cap.position = [0, 46, 0]
        for part in [base, torso, shoulders, head, nose, cap] { body.addChild(part) }

        let ring = ModelEntity(mesh: .generateCylinder(height: 0.6, radius: 21), materials: [UnlitMaterial(color: .white)])
        ring.position = [0, 0.4, 0]
        ring.components.set(OpacityComponent(opacity: 0.85))
        ring.components.set(DynamicLightShadowComponent(castsShadow: false))
        ring.isEnabled = false
        root.addChild(ring)

        let marker = ModelEntity(mesh: .generateCone(height: 10, radius: 6), materials: [UnlitMaterial(color: .white)])
        marker.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])   // point down
        marker.position = [0, 64, 0]
        marker.components.set(DynamicLightShadowComponent(castsShadow: false))
        marker.isEnabled = false
        root.addChild(marker)

        let stars = Entity()
        let starMaterial = UnlitMaterial(color: Palette.dizzy)
        for k in 0..<3 {
            let star = ModelEntity(mesh: .generateBox(size: 3.5, cornerRadius: 0.8), materials: [starMaterial])
            let a = Float(k) * 2 * .pi / 3
            star.position = [cos(a) * 12, 52, sin(a) * 12]
            stars.addChild(star)
        }
        stars.isEnabled = false
        root.addChild(stars)
        return FigureRig(root: root, body: body, ring: ring, marker: marker, stars: stars)
    }

    /// Shows who controls figurine `f`: a disc in their colour, the arrow over mine, a name sign over others'.
    private func dressController(_ f: Int, controller: PlayerID?) {
        var rig = figures[f]
        let player = controller.flatMap { id in players.first { $0.id == id } }
        Self.setEnabled(rig.ring, player != nil)
        Self.setEnabled(rig.marker, controller != nil && controller == me)
        if rig.ringFor != controller {
            if let player {
                let color = UIColor(Color(player: player))
                rig.ring.model?.materials = [UnlitMaterial(color: color)]
                rig.marker.model?.materials = [UnlitMaterial(color: color)]
            }
            rig.ringFor = controller
        }
        if controller == me {
            rig.marker.position.y = 64 + Float(sin(time * 4)) * 2.5
        }
        // Name signs over other players' figurines (mine has the arrow instead).
        let signFor: PlayerID? = (controller != nil && controller != me) ? controller : nil
        if rig.badgeFor != signFor {
            rig.badge?.removeFromParent()
            rig.badge = nil
            if let id = signFor, let player = players.first(where: { $0.id == id }),
               let texture = Self.badgeTexture(player) {
                var material = UnlitMaterial()
                material.color = .init(tint: .white, texture: .init(texture))
                material.blending = .transparent(opacity: .init(floatLiteral: 1))
                let badge = ModelEntity(mesh: Self.badgeMesh, materials: [material])
                badge.position = [0, 72, 0]
                badge.components.set(BillboardComponent())
                badge.components.set(DynamicLightShadowComponent(castsShadow: false))
                rig.root.addChild(badge)
                rig.badge = badge
            }
            rig.badgeFor = signFor
        }
        figures[f] = rig
    }

    /// Redraws every sign and ring (a name or colour changed).
    private func refreshBadges() {
        for f in figures.indices {
            figures[f].badge?.removeFromParent()
            figures[f].badge = nil
            figures[f].badgeFor = nil
            figures[f].ringFor = nil
        }
    }

    private static let badgeMesh = MeshResource.generatePlane(width: 34, height: 24)

    /// The player's avatar over their name in a pill of their colour (a texture, drawn once).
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

    // MARK: The table and the board

    /// The kitchen table: a big cloth with a soft check.
    static func makeTable() -> Entity {
        let table = Entity()
        let cloth = ModelEntity(mesh: .generatePlane(width: 5000, depth: 5000), materials: [lit(Palette.table, roughness: 0.95)])
        cloth.position = [0, -12, 0]
        table.addChild(cloth)
        let stripe = MeshResource.generatePlane(width: 5000, depth: 60)
        let stripeMaterial = lit(Palette.tableCheck, roughness: 0.95)
        for k in -20...20 {
            let s = ModelEntity(mesh: stripe, materials: [stripeMaterial])
            s.position = [0, -11.8, Float(k) * 150]
            table.addChild(s)
            let t = ModelEntity(mesh: stripe, materials: [stripeMaterial])
            t.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
            t.position = [Float(k) * 150, -11.7, 0]
            table.addChild(t)
        }
        for child in table.children { child.components.set(DynamicLightShadowComponent(castsShadow: false)) }
        return table
    }

    /// The chopping board with its markings and wooden rim (cut away at the mugs' mouths).
    static func makeBoard() -> Entity {
        let board = Entity()
        let L = Float(Football.halfLength), W = Float(Football.halfWidth)
        let rim: Float = 12
        let slab = ModelEntity(mesh: .generateBox(width: 2 * L + 2 * rim, height: 12, depth: 2 * W + 2 * rim, cornerRadius: 4),
                               materials: [lit(Palette.board, roughness: 0.85)])
        slab.position = [0, -6, 0]
        board.addChild(slab)

        var paint = UnlitMaterial(color: Palette.line)
        paint.blending = .transparent(opacity: .init(floatLiteral: 0.75))
        func add(_ mesh: MeshResource?, at position: SIMD3<Float>) {
            guard let mesh else { return }
            let e = ModelEntity(mesh: mesh, materials: [paint])
            e.position = position
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            board.addChild(e)
        }
        add(.generateBox(width: 3, height: 0.2, depth: 2 * W), at: [0, 0.15, 0])
        add(ring(radius: 52, width: 3, from: 0, to: 2 * .pi), at: [0, 0.15, 0])
        add(.generateCylinder(height: 0.2, radius: 4), at: [0, 0.2, 0])
        // Arcs in front of each mug.
        add(ring(radius: 95, width: 3, from: -.pi / 2, to: .pi / 2), at: [-L, 0.15, 0])
        add(ring(radius: 95, width: 3, from: .pi / 2, to: 3 * .pi / 2), at: [L, 0.15, 0])

        // The rim: sides, and the ends either side of the mouths.
        let wood = lit(Palette.boardEdge, roughness: 0.75)
        let height: Float = 22
        for side in [-1, 1] as [Float] {
            let wall = ModelEntity(mesh: .generateBox(width: 2 * L + 2 * rim, height: height, depth: rim, cornerRadius: 3),
                                   materials: [wood])
            wall.position = [0, height / 2, side * (W + rim / 2)]
            board.addChild(wall)
        }
        let mouth = Float(Football.goalRadius)
        let piece = W + rim - mouth
        for end in [-1, 1] as [Float] {
            for side in [-1, 1] as [Float] {
                let wall = ModelEntity(mesh: .generateBox(width: rim, height: height, depth: piece, cornerRadius: 3),
                                       materials: [wood])
                wall.position = [end * (L + rim / 2), height / 2, side * (mouth + piece / 2)]
                board.addChild(wall)
            }
        }
        return board
    }

    /// A mug lying on its side behind the goal line, in the colour of the team defending it: coffee-dark inside
    /// the mouth, a handle on top.
    static func makeMug(defendedBy team: Int) -> Entity {
        let mug = Entity()
        let sign: Float = Football.attackSign(team: team) > 0 ? -1 : 1   // the end this team defends
        let L = Float(Football.halfLength), R = Float(Football.goalRadius), h = Float(Football.goalCenterHeight)
        let depth: Float = 70
        let sideways = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])   // a cylinder's axis along x
        let body = ModelEntity(mesh: .generateCylinder(height: depth, radius: R + 5),
                               materials: [lit(Palette.teams[team], roughness: 0.25)])
        body.orientation = sideways
        body.position = [sign * (L + depth / 2), h, 0]
        mug.addChild(body)
        let inside = ModelEntity(mesh: .generateCylinder(height: 2, radius: R - 1), materials: [lit(Palette.coffee, roughness: 0.9)])
        inside.orientation = sideways
        inside.position = [sign * (L + 1.2), h, 0]
        mug.addChild(inside)
        if let lipMesh = ring(radius: R + 2.5, width: 5, from: 0, to: 2 * .pi) {
            let lip = ModelEntity(mesh: lipMesh, materials: [lit(.white, roughness: 0.3)])
            lip.orientation = sideways
            lip.position = [sign * (L + 0.4), h, 0]
            mug.addChild(lip)
        }
        let handle = ModelEntity(mesh: .generateBox(width: 36, height: 18, depth: 9, cornerRadius: 4),
                                 materials: [lit(Palette.teamsDeep[team], roughness: 0.3)])
        handle.position = [sign * (L + depth / 2), h + R + 12, 0]
        mug.addChild(handle)
        return mug
    }

    /// A few giant kitchen things on the far side of the table: a salt shaker, a pepper mill and a fruit bowl.
    static func makeProps() -> Entity {
        let props = Entity()
        let far = -Float(Football.halfWidth) - 140
        let salt = ModelEntity(mesh: .generateCylinder(height: 150, radius: 40), materials: [lit(.white, roughness: 0.2)])
        salt.position = [-260, 63, far - 40]
        let saltCap = ModelEntity(mesh: .generateCylinder(height: 22, radius: 42), materials: [lit(UIColor(white: 0.75, alpha: 1), roughness: 0.2)])
        saltCap.position = [-260, 148, far - 40]
        let pepper = ModelEntity(mesh: .generateCylinder(height: 210, radius: 30),
                                 materials: [lit(UIColor(red: 0.45, green: 0.28, blue: 0.18, alpha: 1), roughness: 0.5)])
        pepper.position = [-150, 93, far - 90]
        let knob = ModelEntity(mesh: .generateSphere(radius: 22), materials: [lit(UIColor(red: 0.45, green: 0.28, blue: 0.18, alpha: 1), roughness: 0.5)])
        knob.position = [-150, 205, far - 90]
        let bowl = ModelEntity(mesh: .generateCylinder(height: 60, radius: 120),
                               materials: [lit(UIColor(red: 0.95, green: 0.55, blue: 0.45, alpha: 1), roughness: 0.4)])
        bowl.position = [240, 18, far - 80]
        props.addChild(salt)
        props.addChild(saltCap)
        props.addChild(pepper)
        props.addChild(knob)
        props.addChild(bowl)
        let fruit: [(UIColor, SIMD3<Float>, Float)] = [
            (UIColor(red: 1, green: 0.6, blue: 0.1, alpha: 1), [200, 70, far - 70], 34),
            (UIColor(red: 0.85, green: 0.15, blue: 0.2, alpha: 1), [265, 72, far - 100], 32),
            (UIColor(red: 0.6, green: 0.8, blue: 0.2, alpha: 1), [285, 68, far - 40], 30),
        ]
        for (color, position, radius) in fruit {
            let e = ModelEntity(mesh: .generateSphere(radius: radius), materials: [lit(color, roughness: 0.4)])
            e.position = position
            props.addChild(e)
        }
        for child in props.children { child.components.set(DynamicLightShadowComponent(castsShadow: false)) }
        return props
    }

    /// A flat ring (or arc between angles `from` and `to`) in the board plane, facing up.
    static func ring(radius: Float, width: Float, from: Float, to: Float, segments: Int = 48) -> MeshResource? {
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let inner = radius - width / 2, outer = radius + width / 2
        for i in 0...segments {
            let a = from + (to - from) * Float(i) / Float(segments)
            positions.append([cos(a) * inner, 0, sin(a) * inner])
            positions.append([cos(a) * outer, 0, sin(a) * outer])
        }
        for i in 0..<segments {
            let a = UInt32(i * 2)
            // Both windings, so the ring shows whichever way it is turned.
            indices += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
            indices += [a, a + 1, a + 2, a + 1, a + 3, a + 2]
        }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: positions.count))
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}
#endif
