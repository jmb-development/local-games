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
/// Camera: behind the plate for the pitch and swing (the strike zone big in the middle), then a high, wide view
/// that follows the ball while it is in play.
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

    /// Kit scales (world units per kit centimetre) for each kind of piece.
    static let figureUnit: Float = 1.3     // a 5.6-tall figurine
    static let mugUnit: Float = 0.8        // a 7.6-tall mug
    static let tomatoUnit: Float = 0.29    // a 0.75-wide tomato (Baseball's ball radius in the zone)
    static let spoonUnit: Float = 0.16     // bowl centre 3.0 from the hands
    static let cookieUnit: Float = 0.97    // a 3.4-radius mound
    /// Surface heights: placemat top, cutting-board top and the cookie mound's top.
    static let placematTop: Float = 0.2
    static let boardTop: Float = 0.4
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
    private var camEye = SIMD3<Float>(0, 4.8, 9)
    private var camTarget = SIMD3<Float>(0, 3.3, -18)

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
    private var spin: Float = 0
    private lazy var shadow = Entity()
    private lazy var zoneFrame = Entity()
    private lazy var target = ModelEntity()
    private lazy var burst = ModelEntity()
    /// Name signs over the batter and the pitcher (each holds one kit badge).
    private lazy var batterBadge = Entity()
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
        b.position = [-4.2, Self.boardTop, 0.6]
        root.addChild(b)
        batter = Piece(entity: b, look: Self.look(team: 0, mark: nil))

        // The wooden spoon: handle along +x from the hands, bowl centre `spoonReach` out.
        spoonPivot.position = Self.pivot
        let spoon = KitchenProps.woodenSpoon(unit: Self.spoonUnit, tone: .light)
        spoon.position = [Self.spoonReach - 8.5 * Self.spoonUnit, -0.75 * Self.spoonUnit, 0]
        KitchenProps.castsShadows(spoon, true)
        spoonPivot.addChild(spoon)
        root.addChild(spoonPivot)

        for badge in [batterBadge, pitcherBadge] {
            badge.isEnabled = false
            root.addChild(badge)
        }
    }

    private func makeBall() {
        let fruit = KitchenProps.cherryTomato(unit: Self.tomatoUnit)
        fruit.position = [0, -1.17 * Self.tomatoUnit, 0]   // the fruit's centre on the ball's origin
        KitchenProps.castsShadows(fruit, true)
        tomato.addChild(fruit)
        ball.addChild(tomato)
        root.addChild(ball)

        shadow = KitchenProps.contactShadow(radius: 0.6)
        root.addChild(shadow)

        burst = ModelEntity(mesh: .generateSphere(radius: 1), materials: [KitchenMaterial.unlit(KitchenPalette.butter)])
        burst.components.set(DynamicLightShadowComponent(castsShadow: false))
        burst.isEnabled = false
        root.addChild(burst)
    }

    /// The strike-zone outline at the plate (chalk) and the pitcher's target dot (butter).
    private func makeZone() {
        let half = Self.zoneScale * 1.0
        let bar: Float = 0.06
        let chalk = KitchenMaterial.unlit(KitchenPalette.chalk)
        for (w, h, x, y) in [(2 * half, bar, 0, half), (2 * half, bar, 0, -half), (bar, 2 * half, half, 0),
                             (bar, 2 * half, -half, 0)] as [(Float, Float, Float, Float)] {
            let e = ModelEntity(mesh: .generateBox(width: w + bar, height: h + bar, depth: bar), materials: [chalk])
            e.position = [x, y, 0]
            zoneFrame.addChild(e)
        }
        zoneFrame.position = [0, Self.zoneY, 0]
        zoneFrame.components.set(OpacityComponent(opacity: 0.6))
        KitchenProps.castsShadows(zoneFrame, false)
        root.addChild(zoneFrame)

        target = ModelEntity(mesh: .generateCylinder(height: 0.04, radius: 0.32),
                             materials: [KitchenMaterial.unlit(KitchenPalette.butter)])
        target.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])   // face the camera
        target.components.set(OpacityComponent(opacity: 0.9))
        target.components.set(DynamicLightShadowComponent(castsShadow: false))
        target.isEnabled = false
        root.addChild(target)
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
        for (i, piece) in fielders.enumerated() {
            let f = piece.entity
            let p = Baseball.fielderPosition(i, hit: hit, at: playTime)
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
        updateZone(client: client, view: view, now: now)
        updateBadges(view: view, me: client.me)
        updateCamera(view: view, hit: hit, ball: ballPosition, playTime: playTime, delta: delta)
    }

    private func colorIndex(of id: PlayerID?) -> Int? {
        guard let id else { return nil }
        return players.first { $0.id == id }?.colorIndex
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
                            now: Double, playTime: Double, delta: Double) -> SIMD3<Float> {
        var position = SIMD3<Float>(0, 0, 0)
        var visible = true
        var moving = true
        switch view.phase {
        case .aim:
            moving = false
            position = Self.pitchWorld(Baseball.PitchPoint(x: Baseball.releasePoint.x, y: Baseball.releasePoint.y,
                                                           depth: 0, released: false))
        case .pitch:
            if let pitch = view.pitch {
                var point = Baseball.pitchPoint(pitch, at: client.pitchTime(at: now))
                // My contact: the ball stops on the spoon until the play arrives.
                if client.myContact != nil, point.depth >= 1 { point.depth = 1 }
                moving = point.released && point.depth < 1
                position = Self.pitchWorld(point)
            }
        case .play:
            if let hit {
                let (p, h) = Baseball.ballInPlay(hit, at: playTime)
                position = Self.world(p, Float(h) + 0.4)
                moving = h > 0.05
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
                    moving = t < 1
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

    /// Tabletop grammar: field of view 38-45 degrees. The pitch view sits low behind the plate (it frames the
    /// strike zone, not the table); the play and between-innings views look down at 35-55 degrees.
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
                eye = SIMD3<Float>(0, 56, 40) + lean * 0.6
                look = SIMD3<Float>(0, 0, -34) + lean
                fov = 45
            } else {
                eye = [0, 4.7, 9]
                look = [0, 3.3, -18]
                fov = 40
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

    private func updateBadges(view: Baseball.PublicView, me: PlayerID) {
        let showBatter = view.batter != nil && view.batter != me && (view.phase == .aim || view.phase == .pitch)
        let showPitcher = view.pitcher != nil && view.pitcher != me && view.phase != .over
        if showBatter, let id = view.batter { setBadge(batterBadge, to: id) }
        if showPitcher, let id = view.pitcher { setBadge(pitcherBadge, to: id) }
        Self.setEnabled(batterBadge, showBatter && !batterBadge.children.isEmpty)
        Self.setEnabled(pitcherBadge, showPitcher && !pitcherBadge.children.isEmpty)
        batterBadge.position = [-4.2, 8.6, 0.6]
        let mound = Baseball.fielderHomes[0]
        pitcherBadge.position = [0, Self.moundTop + 8.4, -Float(mound.y)]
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
    static func pitchWorld(_ point: Baseball.PitchPoint) -> SIMD3<Float> {
        SIMD3(Float(point.x) * zoneScale, zoneY + Float(point.y) * zoneScale, releaseZ * (1 - Float(point.depth)))
    }

    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }
}
#endif
