#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The tabletop diamond in RealityKit, drawn every display frame from `BaseballClient` (the latest view plus this
/// phone's arrival times): a gingham tablecloth, a woven placemat outfield, a cutting-board infield with chalk
/// baselines, bottle-cap bases, a cookie mound and a fence of glazed mugs. Fielders and runners are lacquered peg
/// figurines in team colours (the Basils wear a cream torso band); the batter swings a wooden spoon at a cherry
/// tomato. Materials, lights and props come from the shared kitchen kit (`AppUI/Kitchen`), so this table matches
/// Racing and Table Kickabout.
///
/// Camera: for the pitch and swing, a batter's-eye view from behind the batter's shoulder (`SpoonBallFraming`), so
/// the pitch comes toward you and the whole flight from the pitcher's hand to the plate is in sight: the catcher
/// steps out of the picture, the batter stands in the left foreground, the pitcher just behind the release, and any
/// figure that still crosses the sight line fades. The batter sees their spoon ring on the zone (where the swing
/// will meet the ball) with a power arc of beads around it that fills while the swing is loaded. The tomato is drawn bigger the further it is from the camera, with a dark-edged halo, a
/// fading trail and an approach ring on the strike zone, so it is easy to follow. Then a high, wide view follows
/// the ball while it is in play.
///
/// World mapping: field coordinates (home at the origin, +y out to centre field) sit at `(x, height, -y)`, so the
/// camera looks down -z toward the outfield. The strike zone is at z = 0, centred `zoneY` above the table. One
/// world unit is about a centimetre of this (oversized) table, but pieces use their own kit `unit` so they read at
/// phone size: figures are a little big, the tomato a little small.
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
        .background(SpoonBallScene.backdrop)
    }
}

/// Owns the entities and moves them each frame.
@MainActor
final class SpoonBallScene {
    /// The SwiftUI backdrop behind the RealityView (the kitchen wall), so letterboxing never flashes.
    static let backdrop = KitchenPalette.wall.color

    /// Set-dressing colours not in `KitchenPalette`.
    enum Look {
        /// The woven placemat under the outfield: a warm oat, so both teams read on it.
        static let placemat = HexColor(0xE8DAC0)
        /// Its border stripe: the blue glaze, softened toward linen.
        static let placematBorder = KitchenPalette.glazes[1].mixed(with: KitchenPalette.linen, amount: 0.35)
        /// The cracker home plate.
        static let cracker = KitchenPalette.crust.mixed(with: KitchenPalette.woodRaw, amount: 0.55)
        /// Fence mugs, in turn.
        static let mugs: [HexColor] = [KitchenPalette.glazes[0], KitchenPalette.glazes[1], KitchenPalette.ceramic,
                                       KitchenPalette.glazes[2], KitchenPalette.glazes[3], KitchenPalette.ceramic]
    }

    /// Strike zone: centre height above the table and world units per zone unit.
    static let zoneY = SpoonBallFraming.zoneY
    static let zoneScale = SpoonBallFraming.zoneScale
    /// Where the pitcher lets go (z) and where the catcher's mitt is.
    static let releaseZ = SpoonBallFraming.releaseZ
    static let mittZ: Float = 7
    /// Batter's hands (the spoon's pivot), a little toward the plate from the batter's feet.
    static let pivot = SpoonBallFraming.spoonPivot
    static let spoonReach = SpoonBallFraming.spoonReach
    /// Seconds a swing takes.
    static let swingSeconds = 0.26

    /// Kit scales (world units per kit centimetre) for each kind of piece.
    static let figureUnit: Float = 1.3     // a 5.6-tall figurine
    static let mugUnit: Float = 0.8        // a 7.6-tall mug
    static let tomatoUnit: Float = 0.33    // a 0.86-wide tomato at the plate (drawn bigger further out)
    static let spoonUnit: Float = 0.16     // bowl centre 3.0 from the hands
    static let cookieUnit: Float = 0.97    // a 3.4-radius mound
    /// Surface heights: placemat top, cutting-board top and the cookie mound's top.
    static let placematTop: Float = 0.2
    static let boardTop = SpoonBallFraming.boardTop
    static let moundTop: Float = boardTop + 0.9 * cookieUnit
    static let moundRadius: Float = 3.5 * cookieUnit
    /// The cutting board: a 30 square turned to a diamond, centred halfway to second base.
    static let boardSide: Float = 30

    private(set) lazy var root = Entity()
    var players: [PlayerInfo] = [] {
        didSet { if players != oldValue { badgeCache = [:]; badgeLooks = [:] } }
    }
    var subscription: EventSubscription?

    private lazy var camera = PerspectiveCamera()
    private var isSetUp = false
    private var camEye = SpoonBallFraming.pitchEye
    private var camTarget = SpoonBallFraming.pitchLook

    /// A figurine slot: the entity on the table and the look it was built with (team and mark), so it is only
    /// rebuilt when that changes (sides switch, a new pitcher or batter).
    private struct Piece {
        var entity: Entity
        var look: Int
    }
    private var fielders: [Piece] = []
    private var runners: [Piece] = []
    private var batter = Piece(entity: Entity(), look: -1)
    private lazy var spoonPivot = Entity()
    private lazy var ball = Entity()
    private lazy var tomato = Entity()
    /// A camera-facing ring around the tomato (chalk with a dark edge), so it reads on cloth, wood and wall.
    private lazy var halo = Entity()
    /// Fading tomato-red beads behind the ball in flight, nearest first.
    private var trail: [ModelEntity] = []
    private static let trailCount = 7
    private static let trailStep = 0.03
    /// A dark ring on the strike zone that follows the ball's height and side and closes as it nears the plate.
    private lazy var approach = Entity()
    private var spin: Float = 0
    private lazy var shadow = Entity()
    private lazy var zoneFrame = Entity()
    private lazy var target = Entity()
    /// My spoon ring on the zone (an oval, the size of what the spoon can reach at this power) and its power arc:
    /// dim beads always, lit beads over them up to the loaded power.
    private lazy var reticle = Entity()
    private lazy var reticleOval = Entity()
    private lazy var reticleHot = Entity()
    private var powerBeads: [Entity] = []
    private var powerBeadsLit: [Entity] = []
    private static let powerBeadCount = 13
    private lazy var burst = ModelEntity()
    /// The name sign over the pitcher (one kit badge), in the wide views only: the pitch camera keeps the sky over
    /// the mound clear for the ball, and the top pill already names the batter and the pitcher.
    private lazy var pitcherBadge = Entity()
    private var badgeLooks: [ObjectIdentifier: PlayerID] = [:]
    private var badgeCache: [PlayerID: ModelEntity] = [:]

    init() {}

    deinit { subscription?.cancel() }

    // MARK: Set-up

    func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        camera.camera.near = 0.5
        camera.camera.far = 2400
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = 42
        root.addChild(camera)

        // Lights first: the rig tunes ceramic roughness for materials built after it.
        KitchenLighting.install(on: root, unit: 1, focus: [0, 0, -45], span: 200, cameraYaw: 0)

        let sky = KitchenProps.skyDome(radius: 1100)
        sky.position = [0, 0, -60]
        root.addChild(sky)
        root.addChild(Self.makeTable())
        makeFigures()
        makeBall()
        makeZone()
    }

    /// Tablecloth, placemat, cutting board with chalk lines, bases, cookie mound and the mug fence (static, no
    /// shadows cast).
    private static func makeTable() -> Entity {
        let table = Entity()
        table.name = "table"
        func add(_ entity: Entity, at position: SIMD3<Float>, yaw: Float = 0) {
            entity.position = position
            if yaw != 0 { entity.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
            table.addChild(entity)
        }
        func add(_ mesh: MeshResource, _ material: any RealityKit.Material, at position: SIMD3<Float>, yaw: Float = 0) {
            add(ModelEntity(mesh: mesh, materials: [material]), at: position, yaw: yaw)
        }

        // The gingham cloth, fading into the wall at its edge.
        add(KitchenProps.tableTop(span: 1400, cloth: .gingham(KitchenPalette.ginghamRed), unit: 1, cell: 12),
            at: [0, 0, -60])

        // A woven placemat under the outfield, with a softly coloured border.
        add(.generateBox(width: 180, height: 0.16, depth: 136, cornerRadius: 0.08),
            KitchenMaterial.matteFood(Look.placematBorder), at: [0, 0.08, -44])
        add(.generateBox(width: 172, height: 0.2, depth: 128, cornerRadius: 0.1),
            KitchenMaterial.linen(tint: Look.placemat, repeats: 14), at: [0, 0.1, -44])

        // Foul lines in chalk, out to the fence.
        let chalk = KitchenMaterial.chalk()
        let lineLength = Float(Baseball.fenceDistance)
        for side in [-1, 1] as [Float] {
            let angle = side * .pi / 4
            add(.generateBox(width: 0.35, height: 0.04, depth: lineLength), chalk,
                at: [sin(angle) * lineLength / 2, placematTop + 0.03, -cos(angle) * lineLength / 2], yaw: -angle)
        }

        // The cutting-board infield, turned to a diamond, grain running toward centre field.
        let boardCentre = SIMD3<Float>(0, 0, -Float(Baseball.basePosition(2).y / 2))
        add(.generateBox(width: boardSide, height: boardTop, depth: boardSide, cornerRadius: 0.2),
            KitchenMaterial.wood(.light, grain: true, grainRepeats: 1.5), at: boardCentre + [0, boardTop / 2, 0],
            yaw: .pi / 4)
        // Chalk baselines on the board: home, first, second, third, home.
        for base in 0..<4 {
            let a = Self.world(Baseball.basePosition(base), 0), b = Self.world(Baseball.basePosition((base + 1) % 4), 0)
            let mid = (a + b) / 2, d = b - a
            add(.generateBox(width: 0.3, height: 0.04, depth: simd_length(d)), chalk,
                at: [mid.x, boardTop + 0.02, mid.z], yaw: atan2(d.x, d.z))
        }

        // Bottle-cap bases (steel skirt, cream enamel face) and a cracker for home plate.
        let skirt = MeshResource.generateCylinder(height: 0.5, radius: 1.5)
        let face = MeshResource.generateCylinder(height: 0.08, radius: 1.32)
        for base in 1...3 {
            let p = Self.world(Baseball.basePosition(base), boardTop)
            add(skirt, KitchenMaterial.steelBrushed, at: p + [0, 0.25, 0])
            add(face, KitchenMaterial.enamel(tint: KitchenPalette.chalk), at: p + [0, 0.52, 0])
        }
        add(.generateBox(width: 2.2, height: 0.3, depth: 2.2, cornerRadius: 0.1), KitchenMaterial.matteFood(Look.cracker),
            at: [0, boardTop + 0.15, 0], yaw: .pi / 4)

        // The cookie mound.
        let mound = Baseball.fielderHomes[0]
        add(KitchenProps.cookie(unit: cookieUnit), at: Self.world(mound, boardTop), yaw: 0.4)

        // A fence of mugs, handles out.
        var k = 0
        for degrees in stride(from: -45.0, through: 45.0, by: 6.0) {
            let p = Baseball.polar(Baseball.fenceDistance + 3.5, degrees)
            let mug = KitchenProps.mug(unit: mugUnit, tint: Look.mugs[k % Look.mugs.count])
            add(mug, at: Self.world(p, placematTop), yaw: .pi / 2 - Float(degrees * .pi / 180))
            k += 1
        }
        KitchenProps.castsShadows(table, false)
        return table
    }

    /// A figurine in `team`'s paint (the Basils with their cream band), carrying `mark`'s shape on its pin, with a
    /// soft contact shadow. Faces +X.
    private static func figure(team: Int, mark: Int?) -> Entity {
        let style = TeamColor.spoonBall[min(max(team, 0), 1)]
        let f = KitchenProps.figure(paint: style.bright, deep: style.deep, markIndex: mark, band: style.hasCreamBand,
                                    unit: figureUnit)
        f.addChild(KitchenProps.contactShadow(radius: 2.3 * figureUnit))
        return f
    }

    private static func look(team: Int, mark: Int?) -> Int { team * 100 + (mark ?? -1) + 1 }

    /// Rebuilds `piece` if its team or mark changed, keeping where it stands and whether it shows.
    private func dress(_ piece: inout Piece, team: Int, mark: Int?) {
        let look = Self.look(team: team, mark: mark)
        guard piece.look != look else { return }
        let fresh = Self.figure(team: team, mark: mark)
        fresh.transform = piece.entity.transform
        fresh.isEnabled = piece.entity.isEnabled
        piece.entity.removeFromParent()
        root.addChild(fresh)
        piece = Piece(entity: fresh, look: look)
    }

    private func makeFigures() {
        for home in Baseball.fielderHomes {
            let f = Self.figure(team: 1, mark: nil)
            f.position = Self.ground(home)
            root.addChild(f)
            fielders.append(Piece(entity: f, look: Self.look(team: 1, mark: nil)))
        }
        for _ in 0..<4 {
            let r = Self.figure(team: 0, mark: nil)
            r.isEnabled = false
            root.addChild(r)
            runners.append(Piece(entity: r, look: Self.look(team: 0, mark: nil)))
        }
        let b = Self.figure(team: 0, mark: nil)
        b.position = SpoonBallFraming.batterSpot
        root.addChild(b)
        batter = Piece(entity: b, look: Self.look(team: 0, mark: nil))

        // The wooden spoon: handle along +x from the hands, bowl centre `spoonReach` out.
        spoonPivot.position = Self.pivot
        let spoon = KitchenProps.woodenSpoon(unit: Self.spoonUnit, tone: .light)
        spoon.position = [Self.spoonReach - 8.5 * Self.spoonUnit, -0.75 * Self.spoonUnit, 0]
        KitchenProps.castsShadows(spoon, true)
        spoonPivot.addChild(spoon)
        root.addChild(spoonPivot)

        pitcherBadge.isEnabled = false
        root.addChild(pitcherBadge)
    }

    private func makeBall() {
        let fruit = KitchenProps.cherryTomato(unit: Self.tomatoUnit)
        fruit.position = [0, -1.17 * Self.tomatoUnit, 0]   // the fruit's centre on the ball's origin
        KitchenProps.castsShadows(fruit, true)
        tomato.addChild(fruit)
        ball.addChild(tomato)
        let fruitRadius = 1.3 * Self.tomatoUnit
        halo.addChild(Self.ring(radius: fruitRadius * 1.55, width: fruitRadius * 0.34, colour: KitchenPalette.rubber,
                                opacity: 0.75, z: -0.01))
        halo.addChild(Self.ring(radius: fruitRadius * 1.42, width: fruitRadius * 0.2, colour: KitchenPalette.chalk,
                                opacity: 0.95, z: 0))
        halo.components.set(BillboardComponent())
        ball.addChild(halo)
        root.addChild(ball)

        let bead = MeshResource.generateSphere(radius: fruitRadius * 0.8)
        for k in 0..<Self.trailCount {
            let fade = 1 - Float(k) / Float(Self.trailCount)
            let e = ModelEntity(mesh: bead, materials: [KitchenMaterial.unlit(KitchenPalette.tomato)])
            e.components.set(OpacityComponent(opacity: 0.1 + 0.5 * fade))
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            e.isEnabled = false
            root.addChild(e)
            trail.append(e)
        }

        approach.addChild(Self.ring(radius: 1, width: 0.16, colour: KitchenPalette.rubber, opacity: 1, z: 0))
        approach.isEnabled = false
        root.addChild(approach)

        shadow = KitchenProps.contactShadow(radius: 0.6)
        root.addChild(shadow)

        burst = ModelEntity(mesh: .generateSphere(radius: 1), materials: [KitchenMaterial.unlit(KitchenPalette.butter)])
        burst.components.set(DynamicLightShadowComponent(castsShadow: false))
        burst.isEnabled = false
        root.addChild(burst)
    }

    /// A flat ring standing in the strike-zone plane (facing +z, toward the plate camera).
    private static func ring(radius: Float, width: Float, colour: HexColor, opacity: Float, z: Float) -> Entity {
        let holder = Entity()
        if let mesh = KitchenMeshes.ring(radius: radius, width: width) {
            let e = ModelEntity(mesh: mesh, materials: [KitchenMaterial.unlit(colour, opacity: opacity)])
            e.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
            e.position = [0, 0, z]
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            holder.addChild(e)
        }
        return holder
    }

    /// The strike-zone target at the plate (chalk frame on a dark edge, over a faint chalk pane) and the pitcher's
    /// target (a butter dot in a dark ring).
    private func makeZone() {
        let half = Self.zoneScale * 1.0
        let chalk = KitchenMaterial.unlit(KitchenPalette.chalk)
        let edge = KitchenMaterial.unlit(KitchenPalette.rubber, opacity: 0.7)
        for (bar, material, z) in [(Float(0.2), edge, Float(-0.03)), (Float(0.09), chalk, Float(0))] {
            for (w, h, x, y) in [(2 * half, bar, 0, half), (2 * half, bar, 0, -half), (bar, 2 * half, half, 0),
                                 (bar, 2 * half, -half, 0)] as [(Float, Float, Float, Float)] {
                let e = ModelEntity(mesh: .generateBox(width: w + bar, height: h + bar, depth: 0.04),
                                    materials: [material])
                e.position = [x, y, z]
                zoneFrame.addChild(e)
            }
        }
        let pane = ModelEntity(mesh: .generatePlane(width: 2 * half, height: 2 * half),
                               materials: [KitchenMaterial.unlit(KitchenPalette.chalk, opacity: 0.14)])
        pane.position = [0, 0, -0.05]
        zoneFrame.addChild(pane)
        zoneFrame.position = [0, Self.zoneY, 0]
        zoneFrame.components.set(OpacityComponent(opacity: 0.9))
        KitchenProps.castsShadows(zoneFrame, false)
        root.addChild(zoneFrame)

        let dot = ModelEntity(mesh: .generateCylinder(height: 0.04, radius: 0.32),
                              materials: [KitchenMaterial.unlit(KitchenPalette.butter)])
        dot.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])   // face the camera
        dot.components.set(DynamicLightShadowComponent(castsShadow: false))
        target.addChild(dot)
        target.addChild(Self.ring(radius: 0.42, width: 0.12, colour: KitchenPalette.rubber, opacity: 0.85, z: 0.01))
        target.isEnabled = false
        root.addChild(target)

        // The spoon ring: a dark edge under a chalk line (butter once the swing is loading), a small centre cross.
        reticleOval.addChild(Self.ring(radius: 1, width: 0.12, colour: KitchenPalette.rubber, opacity: 0.8, z: -0.01))
        reticleOval.addChild(Self.ring(radius: 1, width: 0.06, colour: KitchenPalette.chalk, opacity: 1, z: 0))
        reticleHot.addChild(Self.ring(radius: 1, width: 0.075, colour: KitchenPalette.butter, opacity: 1, z: 0.01))
        reticleHot.isEnabled = false
        reticleOval.addChild(reticleHot)
        reticle.addChild(reticleOval)
        let crossMaterial = KitchenMaterial.unlit(KitchenPalette.chalk, opacity: 0.95)
        for (w, h) in [(Float(0.36), Float(0.06)), (Float(0.06), Float(0.36))] {
            let bar = ModelEntity(mesh: .generateBox(width: w, height: h, depth: 0.02), materials: [crossMaterial])
            bar.components.set(DynamicLightShadowComponent(castsShadow: false))
            reticle.addChild(bar)
        }
        let bead = MeshResource.generateSphere(radius: 0.09)
        let dim = KitchenMaterial.unlit(KitchenPalette.rubber, opacity: 0.45)
        let lit = KitchenMaterial.unlit(KitchenPalette.butter)
        for _ in 0..<Self.powerBeadCount {
            let holder = Entity()
            let back = ModelEntity(mesh: bead, materials: [dim])
            back.components.set(DynamicLightShadowComponent(castsShadow: false))
            holder.addChild(back)
            let front = ModelEntity(mesh: bead, materials: [lit])
            front.scale = [1.3, 1.3, 1.3]
            front.position = [0, 0, 0.04]
            front.isEnabled = false
            front.components.set(DynamicLightShadowComponent(castsShadow: false))
            holder.addChild(front)
            reticle.addChild(holder)
            powerBeads.append(holder)
            powerBeadsLit.append(front)
        }
        reticle.isEnabled = false
        root.addChild(reticle)
    }

    // MARK: Per frame

    func update(client: BaseballClient, now: Double, delta: Double) {
        guard let view = client.view else { return }
        let battingSide = view.battingTeam, fieldingSide = view.pitchingTeam
        let pitcherMark = colorIndex(of: view.pitcher), batterMark = colorIndex(of: view.batter)
        for i in fielders.indices {
            dress(&fielders[i], team: fieldingSide, mark: i == 0 ? pitcherMark : nil)
        }
        for i in runners.indices { dress(&runners[i], team: battingSide, mark: nil) }
        dress(&batter, team: battingSide, mark: batterMark)

        let hit = view.phase == .play ? view.hit : nil
        let playTime = client.playTime(at: now)
        let pitchCamera = Self.usesPitchCamera(view: view, hit: hit)
        for (i, piece) in fielders.enumerated() {
            let f = piece.entity
            var p = Baseball.fielderPosition(i, hit: hit, at: playTime)
            if pitchCamera, i == 0 {
                // The pitcher steps back and aside, so the ball leaves the hand in front of the body.
                p = Vec2(Double(SpoonBallFraming.pitcherSpot.x), -Double(SpoonBallFraming.pitcherSpot.y))
            }
            // The catcher would stand on the pitch camera's sight line to the plate: out of the picture then.
            Self.setEnabled(f, !(pitchCamera && i == 1))
            f.position = Self.ground(p)
            // Face the plate at rest, the ball while chasing it.
            let look = hit.map { Baseball.ballInPlay($0, at: playTime).position } ?? .zero
            Self.face(f, along: look - p)
        }

        // Runners: on their bases, or running the play out, facing the next bag.
        var used = 0
        if let hit {
            Self.setEnabled(batter.entity, false)
            for start in 0..<4 {
                let end = hit.runners[start]
                guard end >= 0 else { continue }
                let (s, out) = Baseball.runner(start: start, end: end, hit: hit, at: playTime)
                let r = runners[used].entity
                used += 1
                Self.setEnabled(r, !out && s < 4)
                r.position = Self.ground(Baseball.basePath(s))
                Self.face(r, along: Baseball.basePath(min(s + 0.05, 4)) - Baseball.basePath(s))
            }
        } else {
            Self.setEnabled(batter.entity, view.phase == .aim || view.phase == .pitch || view.phase == .play)
            for base in 1...3 where view.hasRunner(on: base) {
                let r = runners[used].entity
                used += 1
                Self.setEnabled(r, true)
                // A step off the bag toward the next one.
                let s = Double(base) + 0.08
                r.position = Self.ground(Baseball.basePath(s))
                Self.face(r, along: Baseball.basePath(s + 0.05) - Baseball.basePath(s))
            }
        }
        for i in used..<runners.count { Self.setEnabled(runners[i].entity, false) }

        updateSpoon(client: client, view: view, hit: hit, now: now, playTime: playTime)
        let ballPosition = updateBall(client: client, view: view, hit: hit, now: now, playTime: playTime, delta: delta)
        updateZone(client: client, view: view, ball: ballPosition, now: now)
        updateBadges(view: view, me: client.me, pitchCamera: pitchCamera)
        var sightTargets = [Self.pitchWorld(Baseball.PitchPoint(x: Baseball.releasePoint.x, y: Baseball.releasePoint.y,
                                                                depth: 0, released: false)),
                            SIMD3<Float>(0, Self.zoneY, 0)]
        if ball.isEnabled { sightTargets.append(ballPosition) }
        fadeBlockers(targets: sightTargets, active: pitchCamera)
        updateCamera(view: view, hit: hit, ball: ballPosition, playTime: playTime, delta: delta)
    }

    /// The pitch camera is up from the aim to the call (a ball in play switches to the wide view).
    static func usesPitchCamera(view: Baseball.PublicView, hit: Baseball.HitRecord?) -> Bool {
        switch view.phase {
        case .aim, .pitch: return true
        case .play: return hit == nil
        case .switchSides, .over: return false
        }
    }

    /// Fades any figure standing between the camera and the ball, the pitcher's hand or the zone; restores the rest.
    private func fadeBlockers(targets: [SIMD3<Float>], active: Bool) {
        let eye = camEye
        for f in fielders.map(\.entity) + runners.map(\.entity) + [batter.entity] {
            // Read the fade off the entity itself: a figure rebuilt by `dress` starts unfaded, whatever stood there.
            let isFaded = f.components.has(OpacityComponent.self)
            let blocks = active && f.isEnabled
                && targets.contains { SpoonBallFraming.blocks(feet: f.position, eye: eye, target: $0) }
            guard blocks != isFaded else { continue }
            if blocks {
                f.components.set(OpacityComponent(opacity: 0.2))
            } else {
                f.components.remove(OpacityComponent.self)
            }
        }
    }

    private func colorIndex(of id: PlayerID?) -> Int? {
        guard let id else { return nil }
        return players.first { $0.id == id }?.colorIndex
    }

    private func updateSpoon(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                             now: Double, playTime: Double) {
        let mine = view.batter == client.me
        Self.setEnabled(spoonPivot, hit == nil && view.phase != .switchSides && view.phase != .over)
        let height: Double, side: Double
        var progress: Double?
        var load: Float = 0
        if mine {
            height = client.mySwing?.height ?? client.batHeight
            side = client.mySwing.map { $0.x ?? 0 } ?? client.batX
            // Letting go is the contact moment, so the spoon is already crossing the plate then.
            if let at = client.mySwingAt { progress = 0.42 + (now - at) / Self.swingSeconds }
            if let power = client.chargePower(at: now) { load = Float(power) }
        } else {
            height = view.phase == .play ? view.swing?.height ?? 0 : 0
            side = view.phase == .play ? view.swing?.x ?? 0 : 0
            if view.phase == .play, view.swing != nil { progress = 0.42 + playTime / Self.swingSeconds }
        }
        // The hands reach toward the spot, so the bowl crosses the plate where the ring is.
        spoonPivot.position = [Self.pivot.x + Float(side) * Self.zoneScale * 0.9,
                               Self.zoneY + Float(height) * Self.zoneScale, Self.pivot.z]
        // Cocked up and back over the shoulder at rest (further back as the swing loads); level as it crosses the
        // plate; up and round on the follow-through.
        let restYaw = SpoonBallFraming.spoonRestYaw - 0.35 * load
        let restTilt = SpoonBallFraming.spoonRestTilt + 0.25 * load
        let yaw: Float, tilt: Float
        if let progress {
            let p = Float(min(max(progress, 0), 1))
            yaw = p <= 0.42 ? restYaw * (1 - p / 0.42) : (p - 0.42) / 0.58 * 2.2
            tilt = p < 0.45 ? restTilt * (1 - p / 0.45) : 0.7 * (p - 0.45) / 0.55
        } else {
            yaw = restYaw
            tilt = restTilt
        }
        spoonPivot.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: tilt, axis: [0, 0, 1])
    }

    /// Places the tomato (and its shadow and the contact burst); returns its world position.
    private func updateBall(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                            now: Double, playTime: Double, delta: Double) -> SIMD3<Float> {
        var position = SIMD3<Float>(0, 0, 0)
        var visible = true
        var moving = true
        /// Where the ball was `seconds` ago, for the trail (nil before it left the hand or the bat).
        var past: (Double) -> SIMD3<Float>? = { _ in nil }
        let boostCap: Float = Self.usesPitchCamera(view: view, hit: hit) ? 2.6 : 1.8
        switch view.phase {
        case .aim:
            moving = false
            position = Self.pitchWorld(Baseball.PitchPoint(x: Baseball.releasePoint.x, y: Baseball.releasePoint.y,
                                                           depth: 0, released: false))
        case .pitch:
            if let pitch = view.pitch {
                let pitchTime = client.pitchTime(at: now)
                let stopsOnSpoon = client.myContact != nil
                var point = Baseball.pitchPoint(pitch, at: pitchTime)
                // My contact: the ball stops on the spoon until the play arrives.
                if stopsOnSpoon, point.depth >= 1 { point.depth = 1 }
                moving = point.released && point.depth < 1
                position = Self.pitchWorld(point)
                past = { ago in
                    var p = Baseball.pitchPoint(pitch, at: pitchTime - ago)
                    guard p.released else { return nil }
                    if stopsOnSpoon, p.depth >= 1 { p.depth = 1 }
                    return Self.pitchWorld(p)
                }
            }
        case .play:
            if let hit {
                let (p, h) = Baseball.ballInPlay(hit, at: playTime)
                position = Self.world(p, Float(h) + 0.4)
                moving = h > 0.05
                past = { ago in
                    guard playTime - ago >= 0 else { return nil }
                    let (q, k) = Baseball.ballInPlay(hit, at: playTime - ago)
                    return Self.world(q, Float(k) + 0.4)
                }
            } else if let pitch = view.pitch {
                if view.call == .foul {
                    // Popped back over the catcher.
                    let t = Float(playTime)
                    let side: Float = (view.swing?.time ?? pitch.plateTime) < pitch.plateTime ? -1 : 1
                    position = [Float(pitch.x) * Self.zoneScale + side * 6 * t,
                                Self.zoneY + 9 * t - 6 * t * t, 14 * t]
                } else {
                    // On past the plate into the (unseen) catcher's mitt, under the camera.
                    let t = min(1, Float(playTime) / 0.3)
                    moving = t < 1
                    visible = t < 1
                    let plate = Self.pitchWorld(Baseball.PitchPoint(x: pitch.x, y: pitch.y, depth: 1, released: true))
                    position = plate + (SIMD3<Float>(plate.x * 0.6, Self.zoneY - 1.6, Self.mittZ) - plate) * t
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
            // Drawn bigger the further it is from the camera, so it never shrinks to a speck.
            // The wide play view is far off, so cap it lower there: a full-size boost would make the tomato nearly
            // as wide as the fielder catching it.
            let boost = SpoonBallFraming.ballBoost(distance: simd_distance(position, camEye), maxBoost: boostCap)
            ball.scale = [boost, boost, boost]
            // A little topspin while it flies.
            if moving {
                spin = (spin + Float(delta) * 14).truncatingRemainder(dividingBy: 2 * .pi)
                tomato.orientation = simd_quatf(angle: spin, axis: [1, 0, 0])
            }
            let ground = Self.groundHeight(x: position.x, z: position.z)
            shadow.position = [position.x, ground + 0.03, position.z]
            let s = KitchenProps.contactShadowScale(height: max(0, position.y - ground), unit: 0.25)
            shadow.scale = [s, 1, s]
        }
        // The trail: beads where the ball was, smaller and fainter the older they are, only while it flies.
        var lastBead = position
        for (k, bead) in trail.enumerated() {
            let ago = Double(k + 1) * Self.trailStep
            guard visible, moving, let p = past(ago), simd_distance(p, lastBead) < 12 else {
                Self.setEnabled(bead, false)
                continue
            }
            Self.setEnabled(bead, true)
            bead.position = p
            let size = SpoonBallFraming.ballBoost(distance: simd_distance(p, camEye), maxBoost: boostCap)
                * (1 - 0.09 * Float(k + 1))
            bead.scale = [size, size, size]
            lastBead = p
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
            burst.components.set(OpacityComponent(opacity: 0.7 * (1 - Float(age / 0.35))))
        } else {
            Self.setEnabled(burst, false)
        }
        return visible ? position : [0, 0, -30]
    }

    private func updateZone(client: BaseballClient, view: Baseball.PublicView, ball position: SIMD3<Float>,
                            now: Double) {
        let hit = view.phase == .play ? view.hit : nil
        Self.setEnabled(zoneFrame, Self.usesPitchCamera(view: view, hit: hit))
        // The pitcher sees their target while aiming and through the flight; everyone sees where it was aimed once
        // the call is in.
        var aim: Vec2?
        if view.pitcher == client.me {
            if view.phase == .aim { aim = client.aimTarget }
            if view.phase == .pitch, let pitch = view.pitch { aim = Vec2(pitch.aimX, pitch.aimY) }
        }
        if view.phase == .play, hit == nil, let pitch = view.pitch { aim = Vec2(pitch.aimX, pitch.aimY) }
        Self.setEnabled(target, aim != nil)
        if let aim {
            target.position = [Float(aim.x) * Self.zoneScale, Self.zoneY + Float(aim.y) * Self.zoneScale, 0.05]
        }
        updateReticle(client: client, view: view, hit: hit, now: now)

        // The approach ring: on the zone at the ball's side and height, closing onto the ball's size as it arrives.
        let depth = 1 - position.z / Self.releaseZ
        let inFlight = view.phase == .pitch && ball.isEnabled && depth > 0.02 && depth < 0.99
        Self.setEnabled(approach, inFlight)
        if inFlight {
            let fruitRadius = 1.3 * Self.tomatoUnit
            let r = fruitRadius * (1.3 + 2.4 * (1 - depth))
            approach.position = [position.x, position.y, 0.06]
            approach.scale = [r, r, r]
            approach.components.set(OpacityComponent(opacity: 0.2 + 0.7 * depth))
        }
    }

    /// The spoon ring: mine while I bat (following my thumb, frozen where I swung), and everyone's view of the
    /// batter's swing spot once the call is in. Sized to what the spoon reaches at the loaded power.
    private func updateReticle(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                               now: Double) {
        var spot: Vec2?
        var power = 0.5
        var loading = false
        let mine = view.batter == client.me && !view.finished
        if mine, view.phase == .aim || view.phase == .pitch {
            if let swing = client.mySwing {
                spot = Vec2(swing.x ?? 0, swing.height)
                power = swing.power
            } else {
                spot = Vec2(client.batX, client.batHeight)
                if let p = client.chargePower(at: now) {
                    power = p
                    loading = true
                }
            }
        } else if view.phase == .play, hit == nil, let swing = view.swing, let x = swing.x {
            spot = Vec2(x, swing.height)
            power = swing.power
        }
        Self.setEnabled(reticle, spot != nil)
        guard let spot else { return }
        let scale = Float(Baseball.reachScale(power: power))
        let rx = Float(Baseball.reachWidth) * scale * Self.zoneScale
        let ry = Float(Baseball.reachWindow) * scale * Self.zoneScale
        reticle.position = [Float(spot.x) * Self.zoneScale, Self.zoneY + Float(spot.y) * Self.zoneScale, 0.15]
        reticleOval.scale = [rx, ry, 1]
        Self.setEnabled(reticleHot, loading || client.mySwing != nil && mine)
        // The power arc: 270 degrees from bottom-left over the top to bottom-right, just outside the oval.
        let showArc = mine && (loading || client.mySwing != nil)
        let lit = showArc ? Int((Double(Self.powerBeadCount) * (power - BaseballClient.minimumPower)
            / (1 - BaseballClient.minimumPower)).rounded(.up)) : 0
        for (k, bead) in powerBeads.enumerated() {
            Self.setEnabled(bead, showArc)
            guard showArc else { continue }
            let a = (225 - 270 * Float(k) / Float(Self.powerBeadCount - 1)) * .pi / 180
            bead.position = [cos(a) * (rx + 0.28), sin(a) * (ry + 0.28), 0.02]
            Self.setEnabled(powerBeadsLit[k], k < max(1, lit))
        }
    }

    // MARK: Camera

    /// Tabletop grammar: field of view 38-45 degrees. The pitch view is the batter's eye, behind and just above
    /// the batter's shoulder looking out at the pitcher about 10 degrees down (it frames the strike zone and the
    /// whole flight, not the table); the play and between-innings views look down at 35-55 degrees.
    private func updateCamera(view: Baseball.PublicView, hit: Baseball.HitRecord?, ball: SIMD3<Float>,
                              playTime: Double, delta: Double) {
        var eye: SIMD3<Float>, look: SIMD3<Float>, fov: Float
        switch view.phase {
        case .aim, .pitch:
            eye = SpoonBallFraming.pitchEye
            look = SpoonBallFraming.pitchLook
            fov = SpoonBallFraming.pitchFieldOfView
        case .play:
            if hit != nil {
                // Wide, high behind home, leaning toward the ball.
                let lean = SIMD3<Float>(ball.x * 0.5, 0, min(ball.z, 0) * 0.55)
                eye = SIMD3<Float>(0, 56, 40) + lean * 0.6
                look = SIMD3<Float>(0, 0, -34) + lean
                fov = 45
            } else {
                eye = SpoonBallFraming.pitchEye
                look = SpoonBallFraming.pitchLook
                fov = SpoonBallFraming.pitchFieldOfView
            }
        case .switchSides, .over:
            eye = [-34, 46, 34]
            look = [0, 0, -36]
            fov = 45
        }
        let k = Float(1 - exp(-delta * (hit != nil ? 3.2 : 5)))
        camEye += (eye - camEye) * k
        camTarget += (look - camTarget) * k
        camera.camera.fieldOfViewInDegrees += (fov - camera.camera.fieldOfViewInDegrees) * k
        camera.look(at: camTarget, from: camEye, relativeTo: nil)
    }

    // MARK: Signs

    /// Badge card height (it is three times as wide).
    private static let badgeHeight: Float = 2.0

    private func updateBadges(view: Baseball.PublicView, me: PlayerID, pitchCamera: Bool) {
        let showPitcher = !pitchCamera && view.pitcher != nil && view.pitcher != me && view.phase != .over
        if showPitcher, let id = view.pitcher { setBadge(pitcherBadge, to: id) }
        Self.setEnabled(pitcherBadge, showPitcher && !pitcherBadge.children.isEmpty)
        let pitcher = fielders.first?.entity.position ?? Self.world(Baseball.fielderHomes[0], 0)
        pitcherBadge.position = [pitcher.x, Self.moundTop + 8.4, pitcher.z]
    }

    /// Swaps `badge`'s card for `id`'s (drawn once per player and cloned).
    private func setBadge(_ badge: Entity, to id: PlayerID) {
        let key = ObjectIdentifier(badge)
        guard badgeLooks[key] != id, let player = players.first(where: { $0.id == id }) else { return }
        if badgeCache[id] == nil {
            badgeCache[id] = KitchenProps.nameBadge(for: player, height: Self.badgeHeight)
        }
        guard let card = badgeCache[id] else { return }
        for child in Array(badge.children) { child.removeFromParent() }
        badge.addChild(card.clone(recursive: true))
        badgeLooks[key] = id
    }

    // MARK: Mapping

    static func world(_ p: Vec2, _ height: Float) -> SIMD3<Float> { SIMD3(Float(p.x), height, -Float(p.y)) }

    /// A field point standing on whatever is there: the cookie mound, the cutting board or the placemat.
    static func ground(_ p: Vec2) -> SIMD3<Float> {
        let w = world(p, 0)
        return [w.x, groundHeight(x: w.x, z: w.z), w.z]
    }

    /// The table's surface height at world (x, z).
    static func groundHeight(x: Float, z: Float) -> Float {
        let mound = world(Baseball.fielderHomes[0], 0)
        if simd_length(SIMD2<Float>(x - mound.x, z - mound.z)) < moundRadius * 0.85 { return moundTop }
        let centreZ = -Float(Baseball.basePosition(2).y / 2)
        // The board is a square turned 45 degrees: inside when |x| + |dz| is under its half-diagonal.
        if abs(x) + abs(z - centreZ) <= boardSide / 2 * Float(2).squareRoot() { return boardTop }
        return placematTop
    }

    /// Turns a figure (which faces +X) to look along the field direction `d`.
    static func face(_ entity: Entity, along d: Vec2) {
        guard d.length > 0.01 else { return }
        entity.orientation = simd_quatf(angle: Float(atan2(d.y, d.x)), axis: [0, 1, 0])
    }

    /// A pitch point (zone units, depth 0 at the hand ... 1 at the plate) in the world.
    static func pitchWorld(_ point: Baseball.PitchPoint) -> SIMD3<Float> { SpoonBallFraming.pitchWorld(point) }

    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }
}
#endif
