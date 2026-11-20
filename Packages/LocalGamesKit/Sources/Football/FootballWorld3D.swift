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
/// shadows, a glazed-tile court in a wooden frame on a butcher-block counter in a kitchen (`KitchenRoom`: tiled
/// backsplash, wall cabinets, a window, a soft haze), kitchen sieves for goals, salt shakers (Mint) and pepper
/// mills (Mustard) for the players (`FootballPieces`, built by `FootballLook.piece`) and a cherry tomato; jars, a
/// utensil crock and crockery stand along the backsplash behind the far touchline, out of the way of the play. The
/// pieces' body language (facing, lean, stride, kick) comes from `FigureAnimator`, and they tip on the edge of
/// their feet (`FigureAnimator.tipOffset`). Nothing is created per frame: the goal sprinkles come from a fixed pool, sized by the
/// graphics tier, and props, glass and haze follow the tier too.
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
        // The view's shape, so the camera can widen its vertical angle on a squarer iPad screen
        // (`FootballFraming.fittedFOV`); a phone is always 16:9 or wider and keeps its framing.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            scene.viewAspect = size.height > 0 ? Double(size.width / size.height) : 0
        }
        .background(FootballColors.backdrop)
    }
}

/// Owns the RealityKit entities and moves them every rendered frame.
@MainActor
final class Football3DScene {
    // Camera: on the +y sideline, looking across the board at about 35 degrees (the tabletop minimum); glides
    // along x after the ball on a critically damped spring (no jerks when the ball is kicked or a kickoff resets it).
    static let cameraHeight = Float(FootballFraming.cameraHeight)
    static let cameraBack = Float(FootballFraming.cameraBack)
    /// Vertical field of view (degrees). Vertical, so the whole depth of the board (near frame to far frame,
    /// with the backsplash band above it for the scoreboard) fits on every phone shape: a wider screen shows more
    /// of the board's length rather than cutting off the near touchline. About 57 degrees across at 667x375.
    static let baseFOV = Float(FootballFraming.baseFOV)
    static let slowFOV: Float = 29
    /// A gentle lean-in while the goal card is up.
    static let goalFOV: Float = 30.5
    /// Where the camera swings to on a goal: this far short of the goal line, this high, and this far out past
    /// the near touchline, looking into the net.
    static let goalSwingBack: Float = 150
    static let goalSwingHeight: Float = 175
    static let goalSwingSide: Float = 150
    // How far it slides after the ball (and keeps the ball clear of the buttons) and how far the look-at point
    // drifts toward the ball's side: `FootballFraming`.
    /// The follow spring's natural frequency (rad/s): settles in about half a second.
    static let cameraSpring: Double = 4.2

    /// Kit scales (1 cm of the kit = this many scene units). The pieces are built in scene units
    /// (`FootballPieces`: a 36-tall salt on a 14.4 foot, a 47-tall mill on 14; the rules' figureRadius is 15).
    static let tomatoUnit: Float = Float(Football.ballRadius) / 1.3
    /// The counter sits this far below the court's surface (the court frame's height).
    static let tableY: Float = -12
    /// The wooden frame's width round the court.
    static let rim: Float = 12
    /// How far behind the goal line the sieve's rim stands (just behind the frame).
    static let sieveBehind: Float = 14
    /// The kitchen round the board (`KitchenRoom`): 1 cm of its furniture is this many scene units (a kettle
    /// stands a little taller than a figurine), and its back wall stands this far behind the board's far frame,
    /// so the wall sits where the old backsplash did (z = -350) with the jars and crockery in front of it.
    static let roomUnit: Float = 3
    static let roomGap: Float = 168
    /// Half the board's footprint (x, z) including the frame and the goal sieves with their handles.
    static let boardHalfExtent = SIMD2<Float>(Float(Football.halfLength) + 100, Float(Football.halfWidth) + 12)

    /// Goal sprinkles: pool size and how long a burst lasts (seconds).
    static let sprinkleCount = 36
    static let sprinkleLife: Double = 2.4

    /// Name signs: larger than the first build's 14 (they were hard to read at phone size), centred high enough
    /// that the card's bottom edge (badgeY - badgeHeight / 2 = 61.5) clears the tallest piece (the mill, 47.4,
    /// plus its hop) and the dizzy stars over it (52.4 + 2.2).
    static let badgeHeight: Float = 21
    static let badgeY: Float = 72
    /// A piece's soft contact shadow: about 1.42 x its foot radius, so the visible pool sits just round the foot.
    static let shadowScale: Float = 1.42
    /// The controlling player's cue on the board: a ring in their deep colour just outside the foot (this much past
    /// it, this wide) laid on a wider chalk ring (`ringEdge` showing each side), and a token carrying their shape
    /// mark: a deep-colour disc with a chalk face and the shape in their deep colour, on the ring's camera side.
    ///
    /// Readability, on the smallest landscape phone at centre court (1.07 pt per unit, `FootballPieces`; the ring
    /// is seen 35 degrees down, so across the view it is foreshortened to sin 35 = 0.57): the deep band is 3.6
    /// units, 3.9 pt wide side to side (2.2 pt front and back), with 1.2 pt of chalk either side, where the old
    /// band was 2.6 units of the light player colour straight on the green (faint). The chalk edge is what keeps
    /// two pieces apart when they stand together: their rings (radius 18.4 against 15 + 15 between centres at the
    /// closest) cross, and each crossing shows chalk-deep-chalk rather than one colour running into the other.
    /// Each figurine's cue sits a little higher than the last (`markerLift`), so where two cross, one is cleanly on
    /// top instead of flickering.
    ///
    /// The token is `tokenRadius` round (19 across: about 20 x 12 pt at centre court), so the shape (circle,
    /// square, triangle...) reads as well as the colour: the controlled piece is told apart by its shape token
    /// and by my pointer over mine, not by colour alone.
    static let ringGap: Float = 4
    static let ringWidth: Float = 3.6
    static let ringEdge: Float = 1.1
    static let tokenRadius: Float = 9.5
    static let markerLift: Float = 0.25
    /// The ball carrier's ring: chalk, dashed (so it never reads as a team's solid ring, and never as Mustard's
    /// yellow as the old butter ring did), well outside the controller's ring.
    static let carrierRadius: Float = 32
    static let carrierDashes = 14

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
    /// The view's width / height (0 until measured). Below 16:9 (an iPad) the drawn field of view opens up so the
    /// board's length shows as on a phone (`FootballFraming.fittedFOV`).
    var viewAspect: Double = 0
    /// 0…1 of the swing toward the net that was scored in (eased), and that net's end (+1 / -1).
    private var goalSwing: Double = 0
    private var goalEnd: Double = 1
    private var time: Double = 0
    private var lastBall: Vec2?
    /// Who had the ball last frame (a change away from a figurine that isn't dizzy is a kick).
    private var lastOwner: Int?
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

    /// One piece and its decorations.
    private struct FigureRig {
        let root: Entity
        /// Leans for lunges and wobbles when dizzy (purely visual): the whole piece, tipped on its foot's rim.
        let body: Entity
        /// The piece's foot radius (it tips on that rim) and where my pointer floats over it.
        let footRadius: Float
        let pointerTip: Float
        /// The controlling player's ring and shape mark on the board, in their colour. Kept square to the world
        /// (not turned with the piece), so the mark stays upright and on the camera's side.
        let marker: Entity
        /// The "this is you" pointer floating over my figurine.
        let pointer: ModelEntity
        let stars: Entity
        let badge: Entity
        /// The soft round contact shadow under the base.
        let shadow: Entity
        var badgeFor: PlayerID?
        var markerFor: PlayerID?
        var markerIndex: Int?
        /// Facing, lean, stride and kick (see `FigureAnimator`).
        var animator = FigureAnimator()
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
        root.addChild(Self.makeRoom())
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
            rig.marker.position.y += Float(f) * Self.markerLift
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
        ballShadow = KitchenProps.contactShadow(radius: Float(Football.ballRadius) * 1.45)
        root.addChild(ballShadow)

        // Dashes, each 60% of its share of the circle, built once.
        let dashMaterial = KitchenMaterial.unlit(KitchenPalette.chalk)
        let share = 2 * Float.pi / Float(Self.carrierDashes)
        for k in 0..<Self.carrierDashes {
            let from = Float(k) * share
            guard let dash = KitchenMeshes.ring(radius: Self.carrierRadius, width: 3, from: from, to: from + share * 0.6,
                                                segments: 4) else { continue }
            let e = ModelEntity(mesh: dash, materials: [dashMaterial])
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
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let owner = view.ball.owner

        for f in figures.indices where f < view.figures.count {
            let fig = view.figures[f]
            // The ball just left this figurine's feet, and not because it was tackled (the victim goes dizzy):
            // a pass or a shot.
            if let last = lastOwner, last == f, owner != f, !fig.isStunned {
                figures[f].animator.kick(reduceMotion: reduceMotion)
            }
            let pose = figures[f].animator.update(FigureAnimator.Input(fig), dt: delta, scale: view.scale,
                                                  reduceMotion: reduceMotion)
            let rig = figures[f]
            rig.root.position = Self.world(fig.position, y: 0)
            rig.root.orientation = Self.rotation(heading: pose.yaw)
            // Lean forward about -Z (local +X is the facing), sideways about +X (toward local +Z, the left), the
            // piece tipping on the edge of its foot rather than sinking it into the board.
            let tip = FigureAnimator.tipOffset(pitch: pose.pitch, roll: pose.roll, radius: Double(rig.footRadius))
            rig.body.position = [Float(tip.forward), Float(pose.bob + tip.up), Float(tip.left)]
            rig.body.orientation = simd_quatf(angle: Float(-pose.pitch), axis: [0, 0, 1])
                * simd_quatf(angle: Float(pose.roll), axis: [1, 0, 0])
            let squash = Float(pose.squash)
            let wide = 1 + (1 - squash) / 2
            let scale = SIMD3<Float>(wide, squash, wide)
            if rig.body.scale != scale { rig.body.scale = scale }
            // The shadow tightens a touch at the top of each hop.
            KitchenProps.settleContactShadow(rig.shadow, height: Float(pose.bob), unit: 1)
            Self.setEnabled(rig.stars, fig.isStunned)
            if fig.isStunned { rig.stars.orientation = simd_quatf(angle: Float(time * 5), axis: [0, 1, 0]) }
            dressController(f, controller: fig.controller)
            // The ring and mark stay square to the world (undoing the piece's turn), the mark on the camera side.
            if rig.marker.isEnabled { rig.marker.orientation = simd_quatf(angle: Float(pose.yaw), axis: [0, 1, 0]) }
        }
        lastOwner = owner

        // Who has the ball.
        if let o = view.ball.owner, o < view.figures.count {
            // Under the controllers' cues (0.6 and up), so where they cross the team ring stays on top.
            carrierRing.position = Self.world(view.figures[o].position, y: 0.4)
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
        KitchenProps.settleContactShadow(ballShadow, height: Float(b.z), unit: 1)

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
        let wanted = FootballFraming.cameraX(ballX: p.x)
        let w = Self.cameraSpring
        cameraVX += ((wanted - cameraX) * w * w - 2 * w * cameraVX) * dt
        cameraX += cameraVX * dt
        let wantedZ = FootballFraming.focusZ(ballY: p.y)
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
        // The same angle on a phone; wider on a squarer iPad screen, so the sides of the board are not cut off.
        let drawnFOV = Float(FootballFraming.fittedFOV(Double(fov), aspect: viewAspect))
        if abs(camera.camera.fieldOfViewInDegrees - drawnFOV) > 0.001 { camera.camera.fieldOfViewInDegrees = drawnFOV }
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
        // Fewer on lower tiers (36 / 27 / 18).
        for i in 0..<GraphicsSettings.profile.particles(Self.sprinkleCount) {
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

    /// A team's table piece (`FootballLook.piece`: a salt shaker or a pepper mill) with its soft contact shadow,
    /// an anchor for the controller's ring and mark on the board, my pointer, dizzy stars and a name-sign anchor.
    private func makeFigure(team: Int) -> FigureRig {
        let kind = FootballPieces.kind(team: team)
        let foot = FootballPieces.footRadius(kind)
        let root = Entity()
        let body = FootballLook.piece(team: team)
        root.addChild(body)
        // The kit's soft, round, see-through warm pool (strength by graphics tier), not a dark disc.
        let shadow = KitchenProps.contactShadow(radius: Self.shadowScale * foot)
        root.addChild(shadow)

        let marker = Entity()
        marker.position = [0, 0.6, 0]
        marker.isEnabled = false
        root.addChild(marker)

        // A small glossy drop in the player's colour (painted in `dressController`), point down.
        let pointerTip = FootballPieces.pointerTip(kind)
        let pointer = KitchenProps.model(FootballLook.pointerMesh(), KitchenMaterial.toyPaint(KitchenPalette.chalk),
                                         name: "pointer")
        pointer.position = [0, pointerTip, 0]
        pointer.components.set(DynamicLightShadowComponent(castsShadow: false))
        pointer.isEnabled = false
        root.addChild(pointer)

        let stars = Entity()
        let starMaterial = KitchenMaterial.unlit(KitchenPalette.butter)
        let starMesh = MeshResource.generateSphere(radius: 2.2)
        for k in 0..<3 {
            let star = ModelEntity(mesh: starMesh, materials: [starMaterial])
            let a = Float(k) * 2 * .pi / 3
            star.position = [cos(a) * 12, FootballPieces.starsHeight(kind), sin(a) * 12]
            stars.addChild(star)
        }
        KitchenProps.castsShadows(stars, false)
        stars.isEnabled = false
        root.addChild(stars)

        let badge = Entity()
        badge.position = [0, Self.badgeY, 0]
        badge.isEnabled = false
        root.addChild(badge)
        return FigureRig(root: root, body: body, footRadius: foot, pointerTip: pointerTip, marker: marker,
                         pointer: pointer, stars: stars, badge: badge, shadow: shadow)
    }

    /// The controller's cue under a piece with a foot of `foot`: a ring in the player's deep colour just outside
    /// the foot on a wider chalk ring, and on its camera side (+Z) a token with their shape mark (a deep-colour rim,
    /// a chalk face, the shape in their deep colour). Opaque, unlit and flat on the board like the chalk lines;
    /// casts no shadow. See `ringWidth` for the sizes.
    private static func controlMark(colorIndex: Int, foot: Float) -> Entity {
        let mark = Entity()
        let ringRadius = foot + ringGap
        let deep = PlayerTint(buttonIndex: colorIndex).hex
        if let edge = KitchenMeshes.ring(radius: ringRadius, width: ringWidth + 2 * ringEdge) {
            mark.addChild(KitchenProps.model(edge, KitchenMaterial.unlit(KitchenPalette.chalk), name: "ring-edge"))
        }
        if let ring = KitchenMeshes.ring(radius: ringRadius, width: ringWidth) {
            let band = KitchenProps.model(ring, KitchenMaterial.unlit(deep), name: "ring")
            band.position.y = 0.1
            mark.addChild(band)
        }
        let token = Entity()
        token.position = [0, 0, ringRadius + tokenRadius * 0.45]
        let rim = KitchenProps.model(.generateCylinder(height: 0.2, radius: tokenRadius),
                                     KitchenMaterial.unlit(deep), name: "token-rim")
        rim.position = [0, 0.15, 0]
        token.addChild(rim)
        let disc = KitchenProps.model(.generateCylinder(height: 0.2, radius: tokenRadius - 1.4),
                                      KitchenMaterial.unlit(KitchenPalette.chalk), name: "token")
        disc.position = [0, 0.22, 0]
        token.addChild(disc)
        let symbol = PlayerTint.markSymbol(forIndex: colorIndex)
        if let texture = KitchenTextures.markDecal(symbol: symbol) {
            // Inside the chalk face (radius tokenRadius - 1.4), as on the old all-chalk token.
            let size = (tokenRadius - 1.4) * 1.7
            let decal = KitchenProps.model(.generatePlane(width: size, height: size),
                                           KitchenMaterial.unlitTexture(texture, tint: PlayerTint(buttonIndex: colorIndex).hex,
                                                                        key: symbol),
                                           name: "mark")
            // Flat on the token, the shape's top away from the camera (so it stands upright on screen).
            decal.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            decal.position = [0, 0.42, 0]   // over the chalk face's top (0.32)
            token.addChild(decal)
        }
        mark.addChild(token)
        KitchenProps.castsShadows(mark, false)
        return mark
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
                    let mark = Self.controlMark(colorIndex: player.colorIndex, foot: rig.footRadius)
                    mark.name = name
                    rig.marker.addChild(mark)
                }
                rig.pointer.model?.materials = [KitchenMaterial.toyPaint(PlayerTint(index: player.colorIndex).hex)]
            }
            rig.markerFor = controller
            rig.markerIndex = player?.colorIndex
        }
        if controller == me {
            rig.pointer.position.y = rig.pointerTip + Float(sin(time * 4)) * 2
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

    /// The kitchen round the board (the shared `KitchenRoom`): a butcher-block worktop under it, and behind the
    /// far touchline a tiled backsplash, plaster, sage wall cabinets either side of a bright window, a pool of the
    /// window's light on the worktop and a faint warm haze in front of the wall, so the board stays the
    /// sharpest, most colourful thing on screen. The room's own counter props are off: the board keeps its
    /// jars and crockery (`makeProps`).
    ///
    /// Framing (the broadcast camera: eye 330 up and 470 out from the middle, 34 degrees vertical field of
    /// view): the top edge of the screen meets the wall (z = -350) about 74 units above the worktop, so in play
    /// the wall shows as the backsplash band behind the jars with the scoreboard over it; the goal swing (eye 175
    /// up, looking just below level) sees up to about 190, the bottom of the cabinets. Sideways the swing's
    /// widest ray reaches x = 1180 at the wall; the wall runs to x = 1318 (KitchenRoomPlan: 2 x (gap + half
    /// width + max(half width, 250 cm x unit))), so its end never shows.
    static func makeRoom() -> Entity {
        let room = KitchenRoom.build(around: boardHalfExtent, unit: roomUnit, enclosure: .back, counter: .butcherBlock,
                                     wallGap: roomGap, cabinetTint: KitchenPalette.cabinet, window: true,
                                     props: false, haze: true, seed: 0)
        room.position = [0, tableY, 0]
        return room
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
        // The kit's quad carries tangents, so the high tier's glaze ripple shades correctly (same UVs as before:
        // world units / courtRepeat, v = -z).
        court.addChild(KitchenProps.model(KitchenMeshes.floorQuad(min: [-L, -W], max: [L, W], y: 0,
                                                                  uvSize: FootballLook.courtRepeat),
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
    /// sideline, always above the play on screen and never in front of it): jars of pasta, lentils and flour, a
    /// utensil crock, a stack of plates, a bowl of lemons, a salt shaker and a rolling pin in the middle, and
    /// further out (seen when the camera follows the ball to an end, and on the goal swing) a kettle, a cereal
    /// packet, a potted herb, a mug stack and a toaster. Lower graphics tiers keep an even spread of fewer props
    /// (`GraphicsProfile.includesProp`); the jars turn into opaque canisters where glass is off.
    static func makeProps() -> Entity {
        let props = Entity()
        props.name = "props"
        let profile = GraphicsSettings.profile
        var index = 0
        func add(_ make: @autoclosure () -> Entity, _ x: Float, _ z: Float, yaw: Float = 0, y: Float = 0) {
            defer { index += 1 }
            guard profile.includesProp(at: index) else { return }
            let e = make()
            e.position = [x, tableY + y, z]
            if yaw != 0 { e.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
            props.addChild(e)
        }
        let u = roomUnit
        add(FootballLook.utensilCrock(height: 58, radius: 22), -400, -300)
        add(FootballLook.jar(height: 74, radius: 22, fill: KitchenPalette.butter.mixed(with: KitchenPalette.crust, amount: 0.25)),
            -300, -315)
        add(FootballLook.jar(height: 58, radius: 19, fill: KitchenPalette.terracottaPot, level: 0.6), -245, -300)
        add(FootballLook.jar(height: 66, radius: 20, fill: KitchenPalette.linen, level: 0.75), -190, -322)
        add(KitchenProps.saltShaker(unit: 5.5), -110, -290)
        add(KitchenProps.rollingPin(unit: 4), 30, -275, yaw: 0.12)
        // The plates and the lemon bowl are one group each, so they come and go whole.
        let plate: Float = 3.4
        add({ () -> Entity in
            let stack = Entity()
            for k in 0..<3 {
                let p = KitchenProps.plate(unit: plate, tint: k == 1 ? KitchenPalette.glazes[1] : KitchenPalette.ceramic)
                p.position = [0, Float(k) * 2.4 * plate, 0]
                p.orientation = simd_quatf(angle: Float(k) * 0.4, axis: [0, 1, 0])
                stack.addChild(p)
            }
            return stack
        }(), 200, -292)
        add({ () -> Entity in
            let bowl = Entity()
            bowl.addChild(KitchenProps.bowl(unit: 4.5, tint: KitchenPalette.glazes[3]))
            for (dx, dz, turn, lift) in [(Float(-8), Float(3), Float(0.3), Float(18)), (12, -7, -0.9, 20)] {
                let lemon = KitchenProps.lemon(unit: 5)
                lemon.position = [dx, lift, dz]
                lemon.orientation = simd_quatf(angle: turn, axis: [0, 1, 0])
                bowl.addChild(lemon)
            }
            return bowl
        }(), 330, -295)
        add(FootballLook.jar(height: 62, radius: 20, fill: KitchenPalette.cookie, level: 0.55), 430, -312)
        // Further out along the counter.
        add(KitchenProps.kettle(unit: u), -520, -298, yaw: 0.5)
        add(KitchenProps.cerealBox(unit: u, tint: KitchenPalette.butter), 540, -318, yaw: -0.18)
        add(KitchenProps.pottedHerb(unit: u), -640, -305)
        add(KitchenProps.mugStack(unit: u, count: 3), 660, -300, yaw: 0.6)
        add(KitchenProps.toaster(unit: u), -790, -305, yaw: 0.08)
        add(KitchenProps.plateStack(unit: u, count: 4, tint: KitchenPalette.ceramic, accent: KitchenPalette.glazes[1]), 800, -300)
        KitchenProps.castsShadows(props, false)
        return props
    }
}
#endif
