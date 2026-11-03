#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The board as a 3D scene seen by a broadcast camera on the near sideline that slides along with the ball (and
/// leans in during slow motion), drawn from `FootballFrame`s every rendered frame. Everything is built from the
/// shared kitchen kit (`AppUI/Kitchen`): warm key light, gingham cloth, a grained chopping board with chalk lines,
/// glazed mugs for goals, peg figurines and a cherry tomato.
///
/// World mapping (as in Racing's `RaceWorld3D`): a 2D point `(x, y)` sits at `(x, height, y)` in 3D, so the 2D
/// +y side (toward the camera) is RealityKit's +z, and a 2D facing `h` is a rotation of `-h` about +Y. One scene
/// unit is about a centimetre of table (`unit: 1` for the light rig and cloth).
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
    // Camera: on the +y sideline, looking across the board at about 35 degrees (the tabletop minimum); slides
    // along x with the ball.
    static let cameraHeight: Float = 330
    static let cameraBack: Float = 300
    static let baseFOV: Float = 58
    static let slowFOV: Float = 48
    /// Furthest the camera slides from the middle.
    static let cameraTravel: Double = 95

    /// Kit scales (1 cm of the kit = this many scene units).
    static let figureUnit: Float = 10          // a 43-tall figurine on a 14-radius base (figureRadius 15)
    static let tomatoUnit: Float = Float(Football.ballRadius) / 1.3
    /// The goal mug's inner radius (3.75 kit cm) matches the mouth.
    static let mugUnit: Float = Float(Football.goalRadius) / 3.75
    /// The tablecloth sits this far below the board top.
    static let tableY: Float = -12

    static let markerHeight: Float = 56
    static let badgeHeight: Float = 14
    static let badgeY: Float = 66

    private(set) lazy var root = Entity()
    var me: PlayerID? {
        didSet { if me != oldValue { refreshBadges() } }
    }
    var players: [PlayerInfo] = [] {
        didSet {
            if players != oldValue {
                badgeCache.removeAll()
                refreshBadges()
            }
        }
    }
    var subscription: EventSubscription?

    private lazy var camera = PerspectiveCamera()
    private var isSetUp = false
    private var figures: [FigureRig] = []
    // Lazy, like `camera`, so a throwaway scene allocates no entities.
    private lazy var ball = Entity()
    private lazy var ballSpin = Entity()
    private lazy var ballShadow = Entity()
    private lazy var aimMarker = ModelEntity()
    /// The two goal mugs, indexed by the team defending them; each sits in a holder that squashes on a goal.
    private var mugHolders: [Entity] = []
    private var squash: (mug: Int, started: Double)?
    private var squashedForGoals = 0
    private var badgeCache: [PlayerID: ModelEntity] = [:]
    private var cameraX: Double = 0
    private var fov: Float = Football3DScene.baseFOV
    private var time: Double = 0
    private var lastBall: Vec2?

    /// One figurine and its decorations.
    private struct FigureRig {
        let root: Entity
        /// Leans for lunges and wobbles when dizzy (purely visual): the kit figure's "body".
        let body: Entity
        /// The controlling player's shape mark on the board, in their colour.
        let marker: Entity
        /// The "this is you" pointer floating over my figurine.
        let pointer: ModelEntity
        let stars: Entity
        let badge: Entity
        var badgeFor: PlayerID?
        var markerFor: PlayerID?
        var markerIndex: Int?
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

        // Lights first: the rig tunes ceramic roughness for materials built after it.
        KitchenLighting.install(on: root, unit: 1, focus: .zero, span: 700, cameraYaw: 0)

        root.addChild(KitchenProps.skyDome(radius: 3000))
        root.addChild(Self.makeTable())
        root.addChild(Self.makeBoard())
        for team in 0...1 {
            let holder = Self.makeMug(defendedBy: team)
            root.addChild(holder)
            mugHolders.append(holder)
        }
        root.addChild(Self.makeProps())

        for f in 0..<4 {
            let rig = makeFigure(team: Football.team(ofFigure: f))
            root.addChild(rig.root)
            figures.append(rig)
        }

        // The cherry tomato (its centre on the ball's origin) and its soft shadow.
        let fruit = KitchenProps.cherryTomato(unit: Self.tomatoUnit)
        fruit.position = [0, -1.17 * Self.tomatoUnit, 0]
        KitchenProps.castsShadows(fruit, true)
        ballSpin.addChild(fruit)
        ball.addChild(ballSpin)
        root.addChild(ball)
        ballShadow = KitchenProps.contactShadow(radius: Float(Football.ballRadius) * 1.3)
        root.addChild(ballShadow)

        // Where a charging shot is aimed, drawn in chalk on the mug's mouth.
        aimMarker = ModelEntity(mesh: .generateCylinder(height: 1, radius: 7), materials: [KitchenMaterial.chalk()])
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
        let s = KitchenProps.contactShadowScale(height: Float(b.z), unit: 1)
        ballShadow.scale = [s, 1, s]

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

        updateGoalSquash(frame.latest)

        // Camera: follow the ball along the board (ease), lean in a little during slow motion.
        let wanted = min(max(p.x * 0.8, -Self.cameraTravel), Self.cameraTravel)
        cameraX += (wanted - cameraX) * (1 - exp(-2.8 * delta))
        let slow = view.scale < 0.9
        let targetFOV = slow ? Self.slowFOV : Self.baseFOV
        fov += (targetFOV - fov) * Float(1 - exp(-6 * delta))
        camera.camera.fieldOfViewInDegrees = fov
        let focusZ = Float(min(max(p.y * 0.25, -40), 40))
        let eye = SIMD3<Float>(Float(cameraX), Self.cameraHeight, Float(Football.halfWidth) + Self.cameraBack)
        let target = SIMD3<Float>(Float(cameraX), 0, focusZ)
        camera.look(at: target, from: eye, relativeTo: nil)
    }

    /// The mug that was scored in squashes briefly (`AppTheme.Motion.land`), then settles. Skipped under Reduce
    /// Motion.
    private func updateGoalSquash(_ latest: Football.PublicView) {
        let goals = latest.scores.reduce(0, +)
        if latest.phase == .goal, let goal = latest.lastGoal, goals != squashedForGoals {
            squashedForGoals = goals
            if !UIAccessibility.isReduceMotionEnabled {
                squash = (mug: 1 - goal.team, started: time)
            }
        } else if goals < squashedForGoals {
            squashedForGoals = goals   // a new match
        }
        guard let active = squash, active.mug < mugHolders.count else { return }
        let t = time - active.started
        let down = AppTheme.Motion.landDuration, back = 0.32
        let squashed = AppTheme.Motion.landSquash
        let k: Float
        if t < down {
            k = Float(t / down)
        } else if t < down + back {
            // Ease out back to rest (the `setDown` feel).
            k = Float(pow(1 - (t - down) / back, 3))
        } else {
            k = 0
            squash = nil
        }
        mugHolders[active.mug].scale = SIMD3<Float>(repeating: 1) + (squashed - SIMD3<Float>(repeating: 1)) * k
    }

    // MARK: Mapping

    static func world(_ p: Vec2, y: Float) -> SIMD3<Float> { SIMD3(Float(p.x), y, Float(p.y)) }

    static func rotation(heading: Double) -> simd_quatf { simd_quatf(angle: Float(-heading), axis: [0, 1, 0]) }

    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }

    // MARK: Figurines

    /// A kit peg figurine in the team's toy paint (Mustard with its cream collar band, the non-colour team cue),
    /// with a contact shadow, the controller's mark on the board, my pointer, dizzy stars and a name-sign anchor.
    private func makeFigure(team: Int) -> FigureRig {
        let style = TeamColor.kickabout[min(max(team, 0), 1)]
        let root = Entity()
        let figure = KitchenProps.figure(paint: style.bright, deep: style.deep, markIndex: nil,
                                         band: style.hasCreamBand, unit: Self.figureUnit)
        root.addChild(figure)
        let body = figure.findEntity(named: "body") ?? figure
        root.addChild(KitchenProps.contactShadow(radius: 2.1 * Self.figureUnit))

        let marker = Entity()
        marker.position = [0, 0.35, 0]
        marker.isEnabled = false
        root.addChild(marker)

        let pointer = ModelEntity(mesh: .generateCone(height: 10, radius: 6),
                                  materials: [KitchenMaterial.unlit(KitchenPalette.chalk)])
        pointer.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])   // point down
        pointer.position = [0, Self.markerHeight, 0]
        pointer.components.set(DynamicLightShadowComponent(castsShadow: false))
        pointer.isEnabled = false
        root.addChild(pointer)

        let stars = Entity()
        let starMaterial = KitchenMaterial.unlit(KitchenPalette.butter)
        let starMesh = MeshResource.generateSphere(radius: 2.2)
        for k in 0..<3 {
            let star = ModelEntity(mesh: starMesh, materials: [starMaterial])
            let a = Float(k) * 2 * .pi / 3
            star.position = [cos(a) * 12, 50, sin(a) * 12]
            stars.addChild(star)
        }
        KitchenProps.castsShadows(stars, false)
        stars.isEnabled = false
        root.addChild(stars)

        let badge = Entity()
        badge.position = [0, Self.badgeY, 0]
        badge.isEnabled = false
        root.addChild(badge)
        return FigureRig(root: root, body: body, marker: marker, pointer: pointer, stars: stars, badge: badge)
    }

    /// Shows who controls figurine `f`: their shape mark on the board in their colour, the pointer over mine, a
    /// name sign over others'.
    private func dressController(_ f: Int, controller: PlayerID?) {
        var rig = figures[f]
        let player = controller.flatMap { id in players.first { $0.id == id } }
        Self.setEnabled(rig.marker, player != nil)
        Self.setEnabled(rig.pointer, controller != nil && controller == me)
        if rig.markerFor != controller || rig.markerIndex != player?.colorIndex {
            for child in Array(rig.marker.children) { child.removeFromParent() }
            if let player {
                rig.marker.addChild(KitchenProps.playerMarker(index: player.colorIndex, radius: 26))
                rig.pointer.model?.materials = [KitchenMaterial.unlit(PlayerTint(index: player.colorIndex).hex)]
            }
            rig.markerFor = controller
            rig.markerIndex = player?.colorIndex
        }
        if controller == me {
            rig.pointer.position.y = Self.markerHeight + Float(sin(time * 4)) * 2.5
        }
        // Name signs over other players' figurines (mine has the pointer instead).
        let signFor: PlayerID? = (controller != nil && controller != me) ? controller : nil
        if rig.badgeFor != signFor {
            for child in Array(rig.badge.children) { child.removeFromParent() }
            if let id = signFor, let card = badgeCard(id) {
                rig.badge.addChild(card.clone(recursive: true))
            }
            rig.badgeFor = signFor
        }
        Self.setEnabled(rig.badge, signFor != nil && !rig.badge.children.isEmpty)
        figures[f] = rig
    }

    /// The kit's cream name card for `id`, drawn once per player and cloned.
    private func badgeCard(_ id: PlayerID) -> ModelEntity? {
        if let hit = badgeCache[id] { return hit }
        guard let player = players.first(where: { $0.id == id }),
              let card = KitchenProps.nameBadge(for: player, height: Self.badgeHeight) else { return nil }
        badgeCache[id] = card
        return card
    }

    /// Redraws every sign and mark (a name or colour changed).
    private func refreshBadges() {
        for f in figures.indices {
            figures[f].badgeFor = nil
            figures[f].markerFor = nil
            figures[f].markerIndex = nil
            for child in Array(figures[f].badge.children) { child.removeFromParent() }
        }
    }

    // MARK: The table and the board

    /// The kitchen table: blue gingham fading into the wall at its edge.
    static func makeTable() -> Entity {
        let table = KitchenProps.tableTop(span: 5000, cloth: .gingham(KitchenPalette.ginghamBlue), unit: 1, cell: 24)
        table.position = [0, tableY, 0]
        return table
    }

    /// The chopping board with its chalk markings and darker wooden rim (cut away at the mugs' mouths).
    static func makeBoard() -> Entity {
        let board = Entity()
        board.name = "board"
        let L = Float(Football.halfLength), W = Float(Football.halfWidth)
        let rim: Float = 12
        let slab = ModelEntity(mesh: .generateBox(width: 2 * L + 2 * rim, height: -tableY, depth: 2 * W + 2 * rim,
                                                  cornerRadius: 4),
                               materials: [KitchenMaterial.wood(.light, grain: true, grainRepeats: 3)])
        slab.position = [0, tableY / 2, 0]
        board.addChild(slab)

        let chalk = KitchenMaterial.chalk(opacity: 0.85)
        func add(_ mesh: MeshResource?, at position: SIMD3<Float>) {
            guard let mesh else { return }
            let e = ModelEntity(mesh: mesh, materials: [chalk])
            e.position = position
            board.addChild(e)
        }
        add(.generateBox(width: 3, height: 0.2, depth: 2 * W), at: [0, 0.15, 0])
        add(KitchenMeshes.ring(radius: 52, width: 3), at: [0, 0.15, 0])
        add(.generateCylinder(height: 0.2, radius: 4), at: [0, 0.2, 0])
        // Arcs in front of each mug.
        add(KitchenMeshes.ring(radius: 95, width: 3, from: -.pi / 2, to: .pi / 2), at: [-L, 0.15, 0])
        add(KitchenMeshes.ring(radius: 95, width: 3, from: .pi / 2, to: 3 * .pi / 2), at: [L, 0.15, 0])

        // The rim: sides, and the ends either side of the mouths.
        let wood = KitchenMaterial.wood(.dark, grain: true, grainRepeats: 4)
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
        KitchenProps.castsShadows(board, false)
        return board
    }

    /// The kit mug lying on its side behind the goal line, glazed in the colour of the team defending it, with a
    /// cream lip, a dark floor deep inside and the handle on top. Returned inside a holder standing on the goal
    /// line at board level, which is what squashes on a goal.
    static func makeMug(defendedBy team: Int) -> Entity {
        let style = TeamColor.kickabout[min(max(team, 0), 1)]
        let sign: Float = Football.attackSign(team: team) > 0 ? -1 : 1   // the end this team defends
        let L = Float(Football.halfLength), h = Float(Football.goalCenterHeight)
        let u = mugUnit
        let holder = Entity()
        holder.name = "goalMug"
        holder.position = [sign * L, 0, 0]

        let mug = KitchenProps.mug(unit: u, tint: style.bright)
        let lip = KitchenProps.model(KitchenMeshes.torus(major: 3.98 * u, minor: 0.3 * u, segments: 48),
                                     KitchenMaterial.ceramic(), name: "lip")
        lip.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])   // XY torus into the rim's XZ plane
        lip.position = [0, 9.5 * u, 0]
        mug.addChild(lip)
        let floor = KitchenProps.model(.generateCylinder(height: 0.1 * u, radius: 3.7 * u),
                                       KitchenMaterial.matteFood(KitchenPalette.chocolate), name: "floor")
        floor.position = [0, 1.0 * u, 0]
        mug.addChild(floor)

        // Mouth (local +Y) toward the middle of the board, handle (local +X) up.
        let turn = simd_quatf(angle: sign * .pi / 2, axis: [0, 0, 1])
        let spin = sign > 0 ? simd_quatf(angle: 0, axis: [0, 1, 0]) : simd_quatf(angle: .pi, axis: [0, 1, 0])
        mug.orientation = turn * spin
        mug.position = [sign * 9.5 * u, h, 0]
        holder.addChild(mug)
        KitchenProps.castsShadows(holder, false)
        return holder
    }

    /// A few giant kitchen things on the far side of the table: a salt shaker, a teacup and a plate of lemons.
    static func makeProps() -> Entity {
        let props = Entity()
        props.name = "props"
        let far = -Float(Football.halfWidth) - 140
        func add(_ e: Entity, _ position: SIMD3<Float>, yaw: Float = 0) {
            e.position = position + [0, tableY, 0]
            if yaw != 0 { e.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
            props.addChild(e)
        }
        add(KitchenProps.saltShaker(unit: 17), [-280, 0, far - 40])
        add(KitchenProps.teacup(unit: 14, tint: KitchenPalette.glazes[2]), [-120, 0, far - 70], yaw: 0.6)
        let plateUnit: Float = 12
        add(KitchenProps.plate(unit: plateUnit, tint: KitchenPalette.glazes[1]), [250, 0, far - 80])
        add(KitchenProps.lemon(unit: 9), [220, 0.8 * plateUnit, far - 60], yaw: 0.3)
        add(KitchenProps.lemon(unit: 9), [285, 0.8 * plateUnit, far - 110], yaw: -0.9)
        KitchenProps.castsShadows(props, false)
        return props
    }
}
#endif
