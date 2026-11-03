#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The board as a 3D scene seen by a broadcast camera on the near sideline that glides along with the ball (and
/// leans in during slow motion and on a goal), drawn from `FootballFrame`s every rendered frame (RealityKit's own
/// update event, so the figurines and the ball move at the display rate, not the 30 Hz step rate). Everything is
/// built once from the shared kitchen kit (`AppUI/Kitchen`) and `FootballLook`: warm key light with soft
/// shadows, a glazed-tile court in a wooden frame on a butcher-block counter, kitchen sieves for goals, peg
/// figurines in the team colours and a cherry tomato; jars, a utensil crock and crockery stand along a tiled
/// backsplash behind the far touchline, out of the way of the play. Nothing is created per frame: the goal
/// sprinkles come from a fixed pool.
///
/// World mapping (as in Racing's `RaceWorld3D`): a 2D point `(x, y)` sits at `(x, height, y)` in 3D, so the 2D
/// +y side (toward the camera) is RealityKit's +z, and a 2D facing `h` is a rotation of `-h` about +Y. One scene
/// unit is about a centimetre of table (`unit: 1` for the light rig).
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
    // Camera: on the +y sideline, looking across the board at about 35 degrees (the tabletop minimum); glides
    // along x after the ball on a critically damped spring (no jerks when the ball is kicked or a kickoff resets it).
    static let cameraHeight: Float = 330
    static let cameraBack: Float = 300
    /// Vertical field of view (degrees). Vertical, so the whole depth of the board (near frame to far frame,
    /// with the backsplash band above it for the scoreboard) fits on every phone shape: a wider screen shows more
    /// of the board's length rather than cutting off the near touchline. About 57 degrees across at 667x375.
    static let baseFOV: Float = 34
    static let slowFOV: Float = 29
    /// A gentle lean-in while the goal card is up.
    static let goalFOV: Float = 30.5
    /// Where the camera swings to on a goal: this far short of the goal line, this high, and this far out past
    /// the near touchline, looking into the net.
    static let goalSwingBack: Float = 150
    static let goalSwingHeight: Float = 175
    static let goalSwingSide: Float = 150
    /// How far the look-at point drifts toward the ball's side of the board (and the most it drifts), small
    /// enough that the near touchline never slides under the thumbs.
    static let focusFollow: Double = 0.14
    static let focusTravel: Double = 22
    /// Furthest the camera slides from the middle, and how much of the ball's x it follows.
    static let cameraTravel: Double = 125
    static let cameraFollow: Double = 0.62
    /// The follow spring's natural frequency (rad/s): settles in about half a second.
    static let cameraSpring: Double = 4.2

    /// Kit scales (1 cm of the kit = this many scene units).
    static let figureUnit: Float = 10          // a 43-tall figurine on a 14-radius base (figureRadius 15)
    static let tomatoUnit: Float = Float(Football.ballRadius) / 1.3
    /// The counter sits this far below the court's surface (the court frame's height).
    static let tableY: Float = -12
    /// The wooden frame's width round the court.
    static let rim: Float = 12
    /// How far behind the goal line the sieve's rim stands (just behind the frame).
    static let sieveBehind: Float = 14
    /// The backsplash's distance behind the middle of the board.
    static let splashZ: Float = -350

    /// Goal sprinkles: pool size and how long a burst lasts (seconds).
    static let sprinkleCount = 36
    static let sprinkleLife: Double = 2.4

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
    /// A butter ring on the board round whoever has the ball.
    private lazy var carrierRing = Entity()
    /// The two goal sieves' baskets, indexed by the team defending them; the one scored in billows.
    private var baskets: [Entity] = []
    private var billow: (goal: Int, started: Double)?
    private var celebratedGoals = 0
    private var badgeCache: [PlayerID: ModelEntity] = [:]
    private var cameraX: Double = 0
    private var cameraVX: Double = 0
    private var focusZ: Double = 0
    private var fov: Float = Football3DScene.baseFOV
    /// 0…1 of the swing toward the net that was scored in (eased), and that net's end (+1 / -1).
    private var goalSwing: Double = 0
    private var goalEnd: Double = 1
    private var time: Double = 0
    private var lastBall: Vec2?
    /// The goal sprinkles (a fixed pool) and the live burst.
    private var sprinkles: [Sprinkle] = []
    private var sprinkleMaterials: [any RealityKit.Material] = []
    private var burstStarted: Double?

    /// One sprinkle of the goal burst.
    private struct Sprinkle {
        let entity: ModelEntity
        var position: SIMD3<Float> = .zero
        var velocity: SIMD3<Float> = .zero
        var spin: SIMD3<Float> = [1, 0, 0]
        var spinRate: Float = 0
        var angle: Float = 0
        var landed = false
    }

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
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = Self.baseFOV
        root.addChild(camera)

        // Lights first: the rig tunes ceramic roughness for materials built after it. The key comes from the
        // camera's left at 45 degrees, so the soft shadows fall right and away from the viewer.
        KitchenLighting.install(on: root, unit: 1, focus: .zero, span: 640, cameraYaw: 0)

        root.addChild(KitchenProps.skyDome(radius: 3000))
        root.addChild(Self.makeCounter())
        root.addChild(Self.makeCourt())
        for team in 0...1 {
            let (goal, basket) = Self.makeGoal(defendedBy: team)
            root.addChild(goal)
            baskets.append(basket)
        }
        root.addChild(Self.makeProps())
        makeSprinkles()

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

        if let ring = KitchenMeshes.ring(radius: 32, width: 3) {
            let e = ModelEntity(mesh: ring, materials: [KitchenMaterial.unlit(KitchenPalette.butter)])
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            carrierRing.addChild(e)
        }
        carrierRing.isEnabled = false
        root.addChild(carrierRing)

        // Where a charging shot is aimed, drawn in chalk on the goal's mouth.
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
            if fig.isSprinting { lean = 0.14 }
            if fig.isLunging { lean = 0.55 }
            if fig.isDiving { lean = 1.2 }
            if fig.isAiming { lean = -0.15 }
            let speed = Float(min(fig.velocity.length / 230, 1))
            let stride: Float = fig.isSprinting ? 19 : 14
            let bob = fig.isBusy ? 0 : abs(sin(Float(time) * stride)) * 2.2 * speed
            var wobble: Float = 0
            if fig.isStunned && !fig.isDiving { wobble = sin(Float(time) * 12) * 0.25 }
            rig.body.position = [0, bob, 0]
            rig.body.orientation = simd_quatf(angle: -lean, axis: [0, 0, 1]) * simd_quatf(angle: wobble, axis: [1, 0, 0])
            Self.setEnabled(rig.stars, fig.isStunned)
            if fig.isStunned { rig.stars.orientation = simd_quatf(angle: Float(time * 5), axis: [0, 1, 0]) }
            dressController(f, controller: fig.controller)
        }

        // Who has the ball.
        if let o = view.ball.owner, o < view.figures.count {
            carrierRing.position = Self.world(view.figures[o].position, y: 0.55)
            Self.setEnabled(carrierRing, true)
        } else {
            Self.setEnabled(carrierRing, false)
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
                // Renormalised, so the accumulated roll never drifts into a skewed rotation over a long match.
                ballSpin.orientation = simd_normalize(simd_quatf(angle: Float(d / Football.ballRadius), axis: axis)
                                                      * ballSpin.orientation)
            }
        }
        lastBall = p
        ballShadow.position = Self.world(p, y: 0.5)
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

        updateGoal(frame.latest, delta: delta)
        updateCamera(view, latest: frame.latest, ball: p, delta: delta)
    }

    /// Follows the ball along the board on a critically damped spring (smooth through kicks, kickoffs and slow
    /// motion), drifts a little toward the ball's side of the board, and leans in during slow motion and while
    /// the goal card is up.
    private func updateCamera(_ view: Football.PublicView, latest: Football.PublicView, ball p: Vec2, delta: Double) {
        let dt = min(max(delta, 0), 0.05)
        let wanted = min(max(p.x * Self.cameraFollow, -Self.cameraTravel), Self.cameraTravel)
        let w = Self.cameraSpring
        cameraVX += ((wanted - cameraX) * w * w - 2 * w * cameraVX) * dt
        cameraX += cameraVX * dt
        let wantedZ = min(max(p.y * Self.focusFollow, -Self.focusTravel), Self.focusTravel)
        focusZ += (wantedZ - focusZ) * (1 - exp(-3 * dt))
        let targetFOV: Float
        if view.scale < 0.9 {
            targetFOV = Self.slowFOV
        } else if latest.phase == .goal {
            targetFOV = Self.goalFOV
        } else {
            targetFOV = Self.baseFOV
        }
        fov += (targetFOV - fov) * Float(1 - exp(-5 * dt))
        if abs(camera.camera.fieldOfViewInDegrees - fov) > 0.001 { camera.camera.fieldOfViewInDegrees = fov }
        var eye = SIMD3<Float>(Float(cameraX), Self.cameraHeight, Float(Football.halfWidth) + Self.cameraBack)
        var target = SIMD3<Float>(Float(cameraX), 0, Float(focusZ))
        // A goal: the camera swings down and along toward the net the ball went into, looking into its mouth
        // from the board side, then glides back for the kickoff. Not under Reduce Motion (the lean-in stays).
        var swingTo = 0.0
        if latest.phase == .goal, let goal = latest.lastGoal, !UIAccessibility.isReduceMotionEnabled {
            goalEnd = Football.attackSign(team: goal.team)
            swingTo = 1
        }
        goalSwing += (swingTo - goalSwing) * (1 - exp(-(swingTo > goalSwing ? 3.2 : 2.4) * dt))
        if goalSwing > 0.001 {
            let k = Float(goalSwing * goalSwing * (3 - 2 * goalSwing))
            let end = Float(goalEnd), L = Float(Football.halfLength)
            let swingEye = SIMD3<Float>(end * (L - Self.goalSwingBack), Self.goalSwingHeight,
                                        Float(Football.halfWidth) + Self.goalSwingSide)
            // Looking a little above the mouth, so the net sits below the goal card in the middle of the screen.
            let swingTarget = SIMD3<Float>(end * (L + 10), 85, 0)
            eye += (swingEye - eye) * k
            target += (swingTarget - target) * k
        }
        camera.look(at: target, from: eye, relativeTo: nil)
    }

    /// A goal: the sieve that was scored in billows out and settles with one small overshoot, and a burst of
    /// sprinkles in the scoring team's colour pops out of its mouth. The burst is skipped under Reduce Motion
    /// (the billow is small and stays).
    private func updateGoal(_ latest: Football.PublicView, delta: Double) {
        let goals = latest.scores.reduce(0, +)
        if latest.phase == .goal, let goal = latest.lastGoal, goals != celebratedGoals {
            celebratedGoals = goals
            billow = (goal: 1 - goal.team, started: time)
            if !UIAccessibility.isReduceMotionEnabled {
                startBurst(team: goal.team, atEnd: Football.attackSign(team: goal.team))
            }
        } else if goals < celebratedGoals {
            celebratedGoals = goals   // a new match
        }
        if let active = billow, active.goal < baskets.count {
            let t = time - active.started
            let out = 0.12, back = 0.55
            let k: Float
            if t < out {
                k = Float(t / out)
            } else if t < out + back {
                // Settle with one small overshoot (set down, not thrown).
                let u = (t - out) / back
                k = Float(cos(u * .pi * 1.5) * pow(1 - u, 2))
            } else {
                k = 0
                billow = nil
            }
            baskets[active.goal].scale = [1 + 0.22 * k, 1 + 0.06 * k, 1 + 0.06 * k]
        }
        updateBurst(delta: delta)
    }

    // MARK: Sprinkles

    /// The pool: small rounded sticks in four materials (the first is repainted in the scoring team's colour).
    private func makeSprinkles() {
        let mesh = MeshResource.generateBox(width: 7, height: 2, depth: 2, cornerRadius: 1)
        sprinkleMaterials = [KitchenMaterial.toyPaint(TeamColor.kickabout[0].bright),
                             KitchenMaterial.toyPaint(KitchenPalette.butter),
                             KitchenMaterial.toyPaint(KitchenPalette.chalk),
                             KitchenMaterial.toyPaint(KitchenPalette.glazes[2])]
        for i in 0..<Self.sprinkleCount {
            let e = ModelEntity(mesh: mesh, materials: [sprinkleMaterials[i % sprinkleMaterials.count]])
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            e.isEnabled = false
            root.addChild(e)
            sprinkles.append(Sprinkle(entity: e))
        }
    }

    /// Launches every sprinkle from the mouth of the sieve at the `end` (+1 / -1) of the board, back toward the
    /// middle and up, in a fan.
    private func startBurst(team: Int, atEnd end: Double) {
        let teamPaint = KitchenMaterial.toyPaint(TeamColor.kickabout[min(max(team, 0), 1)].bright)
        var seed: UInt32 = 2_654_435_761 &* UInt32(truncatingIfNeeded: celebratedGoals + 1)
        func rand() -> Float {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Float(seed >> 8) / Float(1 << 24)
        }
        let mouth = SIMD3<Float>(Float(end) * Float(Football.halfLength), Float(Football.goalCenterHeight), 0)
        for i in sprinkles.indices {
            var s = sprinkles[i]
            if i % sprinkleMaterials.count == 0 { s.entity.model?.materials = [teamPaint] }
            s.position = mouth + SIMD3<Float>(0, (rand() - 0.5) * 30, (rand() - 0.5) * 50)
            s.velocity = SIMD3<Float>(-Float(end) * (120 + 220 * rand()), 260 + 260 * rand(), (rand() - 0.5) * 260)
            s.spin = simd_normalize(SIMD3<Float>(rand() - 0.5, rand() - 0.5, rand() - 0.5) + SIMD3<Float>(0, 0, 0.01))
            s.spinRate = 6 + 10 * rand()
            s.angle = rand() * 6
            s.landed = false
            s.entity.position = s.position
            s.entity.scale = .one
            Self.setEnabled(s.entity, true)
            sprinkles[i] = s
        }
        burstStarted = time
    }

    /// Moves the live burst: flight under gravity with a little drag, then the sprinkles lie flat where they land
    /// and shrink away at the end.
    private func updateBurst(delta: Double) {
        guard let started = burstStarted else { return }
        let age = time - started
        if age > Self.sprinkleLife {
            for s in sprinkles { Self.setEnabled(s.entity, false) }
            burstStarted = nil
            return
        }
        let dt = Float(min(max(delta, 0), 0.05))
        let fade: Float = age > Self.sprinkleLife - 0.4 ? Float((Self.sprinkleLife - age) / 0.4) : 1
        for i in sprinkles.indices {
            var s = sprinkles[i]
            if !s.landed {
                s.velocity.y -= 900 * dt
                s.velocity *= exp(-0.6 * dt)
                s.position += s.velocity * dt
                s.angle += s.spinRate * dt
                if s.position.y < 1, s.velocity.y < 0 {
                    s.position.y = 1
                    s.landed = true
                    s.velocity = .zero
                    // Lying flat where it fell, at a random turn.
                    s.entity.orientation = simd_quatf(angle: s.angle, axis: [0, 1, 0])
                } else {
                    s.entity.orientation = simd_quatf(angle: s.angle, axis: s.spin)
                }
            }
            s.entity.position = s.position
            if fade < 1 { s.entity.scale = SIMD3<Float>(repeating: max(fade, 0.01)) }
            sprinkles[i] = s
        }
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
        marker.position = [0, 0.6, 0]
        marker.isEnabled = false
        root.addChild(marker)

        let pointer = ModelEntity(mesh: .generateCone(height: 15, radius: 9),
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
            // Control moves between figurines on every pass to a computer-run teammate: the marks are built once
            // per figurine and colour and only switched on and off after that (no entities made mid-match).
            for child in rig.marker.children { Self.setEnabled(child, false) }
            if let player {
                let name = "mark-\(player.colorIndex)"
                if let made = rig.marker.children.first(where: { $0.name == name }) {
                    Self.setEnabled(made, true)
                } else {
                    let mark = KitchenProps.playerMarker(index: player.colorIndex, radius: 26)
                    mark.name = name
                    rig.marker.addChild(mark)
                }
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

    // MARK: The counter, the court and the goals

    /// The kitchen counter: a butcher-block worktop (melting into the wall far away) with a cream tiled
    /// backsplash behind the board.
    static func makeCounter() -> Entity {
        let counter = Entity()
        counter.name = "counter"
        let top = KitchenProps.tableTop(span: 5000, cloth: .wood, unit: 1)
        counter.addChild(top)
        let splash = FootballLook.backsplashWall(width: 2400, height: 420)
        splash.position = [0, 0, splashZ]
        counter.addChild(splash)
        counter.position = [0, tableY, 0]
        return counter
    }

    /// The court: a glazed-tile surface in light and dark bands, crisp chalk markings (touchlines, goal lines,
    /// halfway line, centre circle and spot, a box and a spot in front of each goal, corner arcs), framed by a
    /// dark wooden rim that is cut away at the goal mouths. The near side of the frame is lower, so it never
    /// hides a figurine's feet.
    static func makeCourt() -> Entity {
        let court = Entity()
        court.name = "court"
        let L = Float(Football.halfLength), W = Float(Football.halfWidth)
        let frameWood = KitchenMaterial.wood(.dark, grain: true, grainRepeats: 4)

        // The frame's base slab (its sides show as the board's edge) and the tiles on top.
        let slab = KitchenProps.model(.generateBox(width: 2 * L + 2 * rim, height: -tableY, depth: 2 * W + 2 * rim,
                                                   cornerRadius: 3), frameWood, name: "slab")
        slab.position = [0, tableY / 2 - 0.05, 0]
        court.addChild(slab)
        court.addChild(KitchenProps.model(FootballLook.floor(min: [-L, -W], max: [L, W], y: 0,
                                                             uvRepeat: FootballLook.courtRepeat),
                                          FootballLook.court(), name: "tiles"))

        // Chalk markings, just above the tiles.
        let chalk = KitchenMaterial.chalk(opacity: 0.95)
        let y: Float = 0.25, line: Float = 3
        func add(_ mesh: MeshResource?, at position: SIMD3<Float>, yaw: Float = 0) {
            guard let mesh else { return }
            let e = ModelEntity(mesh: mesh, materials: [chalk])
            e.position = position
            if yaw != 0 { e.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
            court.addChild(e)
        }
        func bar(from a: SIMD2<Float>, to b: SIMD2<Float>) {
            let d = b - a
            let size = SIMD3<Float>(max(abs(d.x), line), 0.2, max(abs(d.y), line))
            add(.generateBox(size: size), at: [(a.x + b.x) / 2, y, (a.y + b.y) / 2])
        }
        let inset: Float = 7
        let gx = L - inset, gz = W - inset
        bar(from: [-gx, -gz], to: [gx, -gz])      // far touchline
        bar(from: [-gx, gz], to: [gx, gz])        // near touchline
        bar(from: [-gx, -gz], to: [-gx, gz])      // goal lines
        bar(from: [gx, -gz], to: [gx, gz])
        bar(from: [0, -gz], to: [0, gz])          // halfway line
        add(KitchenMeshes.ring(radius: 52, width: line, segments: 64), at: [0, y, 0])
        add(.generateCylinder(height: 0.2, radius: 4.5), at: [0, y, 0])
        for end in [-1, 1] as [Float] {
            // The box in front of each goal, and its spot.
            let depth: Float = 78, half: Float = 96
            bar(from: [end * gx, -half], to: [end * (gx - depth), -half])
            bar(from: [end * gx, half], to: [end * (gx - depth), half])
            bar(from: [end * (gx - depth), -half], to: [end * (gx - depth), half])
            let small: Float = 30, smallHalf: Float = 50
            bar(from: [end * gx, -smallHalf], to: [end * (gx - small), -smallHalf])
            bar(from: [end * gx, smallHalf], to: [end * (gx - small), smallHalf])
            bar(from: [end * (gx - small), -smallHalf], to: [end * (gx - small), smallHalf])
            add(.generateCylinder(height: 0.2, radius: 3.5), at: [end * (gx - 58), y, 0])
            // The arc at the top of the box.
            let arcFrom: Float = end > 0 ? .pi - 0.75 : -0.75
            add(KitchenMeshes.ring(radius: 34, width: line, from: arcFrom, to: arcFrom + 1.5, segments: 20),
                at: [end * (gx - 58), y, 0])
            // Corner arcs.
            for side in [-1, 1] as [Float] {
                let start: Float = end > 0 ? (side > 0 ? .pi : .pi / 2) : (side > 0 ? 1.5 * .pi : 0)
                add(KitchenMeshes.ring(radius: 12, width: line, from: start, to: start + .pi / 2, segments: 10),
                    at: [end * gx, y, side * gz])
            }
        }

        // The frame: the far side, the lower near side, and the ends either side of the mouths.
        let tall: Float = 20, low: Float = 12
        for (side, height) in [(-1 as Float, tall), (1 as Float, low)] {
            let wall = KitchenProps.model(.generateBox(width: 2 * L + 2 * rim, height: height, depth: rim, cornerRadius: 3),
                                          frameWood, name: "frame")
            wall.position = [0, height / 2, side * (W + rim / 2)]
            court.addChild(wall)
        }
        let mouth = Float(Football.goalRadius) - 2
        let piece = W + rim - mouth
        for end in [-1, 1] as [Float] {
            for side in [-1, 1] as [Float] {
                let wall = KitchenProps.model(.generateBox(width: rim, height: tall, depth: piece, cornerRadius: 3),
                                              frameWood, name: "frame")
                wall.position = [end * (L + rim / 2), tall / 2, side * (mouth + piece / 2)]
                court.addChild(wall)
            }
        }
        KitchenProps.castsShadows(court, false)
        return court
    }

    /// The goal at the end `team` defends: a kitchen sieve on its side (rim in that team's enamel, steel mesh
    /// net) standing just behind the goal line, its mouth on the board's mouth. Returns the goal and its basket.
    static func makeGoal(defendedBy team: Int) -> (goal: Entity, basket: Entity) {
        let end: Float = Football.attackSign(team: team) > 0 ? -1 : 1   // the end this team defends
        let built = FootballLook.sieve(team: team, mouthBehind: sieveBehind)
        let holder = Entity()
        holder.name = "goal"
        holder.position = [end * Float(Football.halfLength), 0, 0]
        // Built for the +x end; the -x end is the same sieve turned half a turn.
        if end < 0 { holder.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0]) }
        holder.addChild(built.goal)
        return (holder, built.basket)
    }

    /// The set dressing along the backsplash, all behind the far side of the frame (so, seen from the near
    /// sideline, always above the play on screen and never in front of it): glass jars of pasta, lentils and
    /// flour, a utensil crock, a stack of plates, a bowl of lemons, a salt shaker and a rolling pin.
    static func makeProps() -> Entity {
        let props = Entity()
        props.name = "props"
        func add(_ e: Entity, _ x: Float, _ z: Float, yaw: Float = 0, y: Float = 0) {
            e.position = [x, tableY + y, z]
            if yaw != 0 { e.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
            props.addChild(e)
        }
        add(FootballLook.utensilCrock(height: 58, radius: 22), -400, -300)
        add(FootballLook.jar(height: 74, radius: 22, fill: KitchenPalette.butter.mixed(with: KitchenPalette.crust, amount: 0.25)),
            -300, -315)
        add(FootballLook.jar(height: 58, radius: 19, fill: KitchenPalette.terracottaPot, level: 0.6), -245, -300)
        add(FootballLook.jar(height: 66, radius: 20, fill: KitchenPalette.linen, level: 0.75), -190, -322)
        add(KitchenProps.saltShaker(unit: 5.5), -110, -290)
        add(KitchenProps.rollingPin(unit: 4), 30, -275, yaw: 0.12)
        let plate: Float = 3.4
        for k in 0..<3 {
            add(KitchenProps.plate(unit: plate, tint: k == 1 ? KitchenPalette.glazes[1] : KitchenPalette.ceramic),
                200, -292, yaw: Float(k) * 0.4, y: Float(k) * 2.4 * plate)
        }
        add(KitchenProps.bowl(unit: 4.5, tint: KitchenPalette.glazes[3]), 330, -295)
        add(KitchenProps.lemon(unit: 5), 322, -292, yaw: 0.3, y: 18)
        add(KitchenProps.lemon(unit: 5), 342, -302, yaw: -0.9, y: 20)
        add(FootballLook.jar(height: 62, radius: 20, fill: KitchenPalette.cookie, level: 0.55), 430, -312)
        KitchenProps.castsShadows(props, false)
        return props
    }
}
#endif
