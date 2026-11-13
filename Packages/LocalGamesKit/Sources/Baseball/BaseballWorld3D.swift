#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The tabletop diamond in RealityKit, drawn every display frame from `BaseballClient` (the latest view plus this
/// phone's arrival times). A toy on a real kitchen table (docs/ART_DIRECTION.md, the Kickabout recipe): a fan of
/// oat linen for the outfield on a walnut table, a cutting-board infield with chalk lines, saucers for bases, a
/// cookie mound, a cracker home plate and a fence of real mugs; a bowl of lemons on a tea towel and a kettle at
/// the sides frame it. The teams are Table Kickabout's pieces
/// (`SpoonBallLook`): the Tomatoes salt shakers, the Basils pepper mills with their cream band; the batter swings
/// a wooden spoon at a cherry tomato, and the batter's and pitcher's players have their mark on a chalk token in
/// front of the piece.
///
/// Camera: the shots in `SpoonBallFraming` (worked out there). While a pitch is aimed and thrown, the batter and
/// everyone watching see the strike-zone view: low behind the plate, over the crouching catcher, straight out at
/// the pitcher through the zone frame; the pitcher's own phone has a raised view from behind the plate; once the
/// ball is in play, the high field shot from behind home shows every fielder. Moves between them are a short
/// critically damped glide (`SpoonBallCamera`), a cut under Reduce Motion. The catcher crouches behind the plate
/// in every shot.
///
/// Reading the play: the tomato comes straight at the batting camera and grows; a butter frame closes on the zone
/// frame as it comes and meets it as the ball crosses, and the zone lights up butter at the moment to let go; on
/// the batter's own phone the spoon ring (where they aim; it shrinks as the swing loads) faces the camera on the
/// zone, and the batter holds the spoon out to it, cocking it back as the swing loads; a mark on the zone frame
/// shows where the pitch crossed, and a ring closes on the glove spot of every fielding chance (tap when it
/// closes). Contact is graded on screen: a burst and a ring of light at the point of contact, bigger for
/// Perfect, and the ball leaves the spoon the instant the batter lets go.
///
/// World mapping: field coordinates (home at the origin, +y out to centre field) sit at `(x, height, -y)`.
/// Everything static is built once in `setUp`; nothing is created per frame.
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
    typealias F = SpoonBallFraming

    /// The SwiftUI backdrop behind the RealityView (the kitchen wall), so letterboxing never flashes.
    static let backdrop = KitchenPalette.wall.color

    /// Set-dressing colours not in `KitchenPalette`.
    enum Look {
        /// The linen outfield: a warm oat, so both teams read on it.
        static let outfield = HexColor(0xE8DAC0)
        /// Its hem: the blue glaze, softened toward linen.
        static let hem = KitchenPalette.glazes[1].mixed(with: KitchenPalette.linen, amount: 0.35)
        /// The cracker home plate.
        static let cracker = KitchenPalette.crust.mixed(with: KitchenPalette.woodRaw, amount: 0.55)
        /// Fence mugs, in turn.
        static let mugs: [HexColor] = [KitchenPalette.glazes[0], KitchenPalette.ceramic, KitchenPalette.glazes[1],
                                       KitchenPalette.ceramic, KitchenPalette.glazes[3], KitchenPalette.ceramic,
                                       KitchenPalette.glazes[2]]
    }

    // MARK: Sizes

    static let figureUnit = F.figureUnit
    /// Real-size mugs for the fence (14 tall), a 7 cm cookie for the mound, small saucers for the bases.
    static let mugUnit: Float = 1.5
    static let cookieUnit: Float = 1.2
    static let saucerUnit: Float = 0.22
    /// The wooden spoon: 21.5 kit cm from the grip to the bowl's centre, so the bowl is `spoonReach` from the hands.
    static let spoonUnit: Float = F.spoonReach / 21.5
    /// The cutting board: a square turned to a diamond, centred halfway to second base, big enough for the
    /// batter (and their mark token beside the box) and the catcher behind the plate to stand on: its edge
    /// passes |x| = 13.4 beside the plate and its near corner is 13.4 behind it.
    static let boardSide: Float = 46
    /// Half the batter's box (a chalk rectangle round the batter's feet): a piece's foot (2.4) and a little room;
    /// its near side stops at x = -3.6, clear of the zone frame.
    static let boxHalf = SIMD2<Float>(2.8, 3.2)
    static let boardTop = F.boardTop
    static let placematTop = F.placematTop
    static let moundTop: Float = boardTop + 0.9 * cookieUnit
    static let moundRadius: Float = 3.5 * cookieUnit
    /// Seconds a swing takes, and where in it the spoon is when the thumb lets go (just before level).
    static let swingSeconds = 0.26
    static let swingAtTap = 0.36
    /// The ring on a fielding chance's glove spot, once closed.
    static let gloveRingRadius: Float = 2.6
    /// Fading beads behind the ball in flight: how many (tier-scaled) and how far apart in time.
    static let trailStep = 0.03
    /// The cracker home plate: a 3.0 square turned to a diamond, so |x| + |z| reaches 2.12 at its corners.
    static let crackerHalfDiagonal: Float = 2.2

    private(set) lazy var root = Entity()
    var players: [PlayerInfo] = []
    var subscription: EventSubscription?

    private lazy var camera = PerspectiveCamera()
    /// Where the camera is between shots, and whether it has been placed yet (the first frame cuts).
    private var rig = SpoonBallCamera()
    private var rigPlaced = false
    private var isSetUp = false
    private var time: Double = 0

    /// A piece slot: the entity on the table, its "body" (leaned and bobbed), the look it was built with (team
    /// and mark, so it is only rebuilt when that changes), its height (for the pointer), its mark token (if it
    /// carries a player's mark) and where it stood last frame (for the run bob).
    private struct Piece {
        var entity: Entity
        var body: Entity
        var look: Int
        var height: Float = F.figureHeight
        var token: Entity?
        var last: SIMD3<Float> = .zero
        /// The body's scale as built (the catcher's is squashed from it into a crouch).
        var bodyScale: SIMD3<Float> = [1, 1, 1]
    }
    private var fielders: [Piece] = []
    private var runners: [Piece] = []
    private var batter = Piece(entity: Entity(), body: Entity(), look: -1)

    private lazy var spoonPivot = Entity()
    private lazy var ball = Entity()
    private lazy var tomato = Entity()
    /// A camera-facing ring around the tomato (chalk with a dark edge), so it reads on cloth, wood and stone.
    private lazy var halo = Entity()
    private var trail: [ModelEntity] = []
    private var spin: Float = 0
    private lazy var shadow = Entity()
    /// The pitch's own shadow: firmer than a contact shadow and the same size all the way in, so the batter can
    /// watch it run along the board to the plate.
    private lazy var pitchShadow = Entity()

    private lazy var zoneFrame = Entity()
    /// The pitcher's target on the zone (a butter dot in a dark ring) and where the pitch actually crossed.
    private lazy var aimDot = Entity()
    private lazy var crossMark = Entity()
    /// The batter's spoon ring on the zone (an oval of unit radius, scaled each frame to the swing's reach) and
    /// the dot in its middle (the sweet spot).
    private lazy var spoonRing = Entity()
    private lazy var spoonRingOval = Entity()
    private lazy var spoonDot = Entity()
    /// The batter's timing cue: a butter frame in the zone plane (two sides and a top bar, each a unit-length
    /// holder scaled every frame) that closes on the zone frame as the pitch comes in.
    private lazy var timingFrame = Entity()
    private lazy var timingTop = Entity()
    private lazy var timingLeft = Entity()
    private lazy var timingRight = Entity()
    /// The "now" mark: a butter pane over the zone that warms up as the pitch arrives and is full on in the
    /// Perfect band (`SpoonBallFraming.zoneGlow`).
    private lazy var zoneGlow = Entity()
    /// The timing rings on a fielding chance's glove spot: the closed ring and the one closing on it.
    private lazy var gloveRing = Entity()
    private lazy var gloveApproach = Entity()
    /// A ring of light that spreads on the table from the glove on a catch, and one facing the plate camera
    /// that spreads from the point of contact (butter for Perfect, chalk for Good).
    private lazy var shock = Entity()
    private lazy var contactShock = Entity()
    private lazy var contactShockButter = Entity()
    private lazy var contactShockChalk = Entity()
    private lazy var burst = ModelEntity()
    /// The pointer over my own figurine (the batter or the pitcher).
    private lazy var pointer = ModelEntity()
    private var pointerColour: Int?

    init() {}

    deinit { subscription?.cancel() }

    // MARK: Set-up

    func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        camera.camera.near = 1
        camera.camera.far = 3000
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = rig.fieldOfView
        root.addChild(camera)
        camera.look(at: rig.look, from: rig.eye, relativeTo: nil)

        // Lights first: the rig tunes ceramic roughness for materials built after it. The key comes from the
        // camera's left at 45 degrees, so the soft shadows fall right and away, across the diamond.
        KitchenLighting.install(on: root, unit: Self.figureUnit, focus: [0, 0, -45], span: 240, cameraYaw: 0)

        root.addChild(Self.makeTable())
        root.addChild(Self.makeField())
        root.addChild(Self.makeProps())
        makeFigures()
        makeBall()
        makeZone()
        makeRings()
    }

    /// The kitchen table: walnut boards (`SpoonBallLook.table`), far wider than the camera ever sees, with a soft
    /// pool of window light across the infield.
    private static func makeTable() -> Entity {
        let counter = Entity()
        counter.name = "table"
        counter.addChild(SpoonBallLook.table(min: [-900, -900], max: [900, 300], y: 0))
        // The pool lifts its plane 0.002 x its size (0.3 here) above its origin: put it just over the board, under
        // the chalk lines and the timing rings, so it warms the infield without washing them out.
        let pool = KitchenAtmosphere.lightPool(width: 150, depth: 110)
        pool.position = [12, boardTop + 0.01 - 0.3, -34]
        counter.addChild(pool)
        KitchenProps.castsShadows(counter, false)
        return counter
    }

    /// The field: the linen outfield fan with its hem, chalk foul lines, the cutting-board infield with chalk
    /// baselines and a batter's box, saucer bases, the cracker plate, the cookie mound and the mug fence.
    private static func makeField() -> Entity {
        let field = Entity()
        field.name = "field"
        func add(_ entity: Entity, at position: SIMD3<Float>, yaw: Float = 0) {
            entity.position = position
            if yaw != 0 { entity.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
            field.addChild(entity)
        }
        func add(_ mesh: MeshResource?, _ material: any RealityKit.Material, at position: SIMD3<Float>, yaw: Float = 0) {
            add(KitchenProps.model(mesh, material), at: position, yaw: yaw)
        }

        // The outfield: a fan of oat linen from home plate out past the fence (a ring arc from the centre), on a
        // slightly bigger fan of the hem colour. Field angle a (degrees from centre) is ring angle a - 90.
        let spread: Float = 52 * .pi / 180
        let from = -.pi / 2 - spread, to = -.pi / 2 + spread
        add(KitchenMeshes.ring(radius: 57, width: 114, from: from - 0.02, to: to + 0.02, segments: 40),
            KitchenMaterial.matteFood(Look.hem), at: [0, placematTop - 0.08, 0])
        add(KitchenMeshes.ring(radius: 54.5, width: 109, from: from, to: to, segments: 40),
            KitchenMaterial.linen(tint: Look.outfield, repeats: 12), at: [0, placematTop, 0])

        // Foul lines in chalk, out to the fence.
        let chalk = KitchenMaterial.chalk()
        let lineLength = Float(Baseball.fenceDistance)
        for side in [-1, 1] as [Float] {
            let angle = side * .pi / 4
            add(.generateBox(width: 0.5, height: 0.04, depth: lineLength), chalk,
                at: [sin(angle) * lineLength / 2, placematTop + 0.03, -cos(angle) * lineLength / 2], yaw: -angle)
        }

        // The cutting-board infield, turned to a diamond, grain running toward centre field.
        let boardCentre = SIMD3<Float>(0, 0, -Float(Baseball.basePosition(2).y / 2))
        add(.generateBox(width: boardSide, height: boardTop, depth: boardSide, cornerRadius: 0.3),
            KitchenMaterial.wood(.light, grain: true, grainRepeats: 1.5), at: boardCentre + [0, boardTop / 2, 0], yaw: .pi / 4)
        // Chalk baselines on the board: home, first, second, third, home.
        for base in 0..<4 {
            let a = F.world(Baseball.basePosition(base), height: 0), b = F.world(Baseball.basePosition((base + 1) % 4), height: 0)
            let mid = (a + b) / 2, d = b - a
            add(.generateBox(width: 0.45, height: 0.04, depth: simd_length(d)), chalk,
                at: [mid.x, boardTop + 0.02, mid.z], yaw: atan2(d.x, d.z))
        }
        // The batter's box: a chalk outline round where the batter stands.
        let box = F.batterSpot, half = boxHalf
        for (w, d, dx, dz) in [(2 * half.x + 0.3, Float(0.3), Float(0), -half.y), (2 * half.x + 0.3, 0.3, 0, half.y),
                               (0.3, 2 * half.y, -half.x, 0), (0.3, 2 * half.y, half.x, 0)] as [(Float, Float, Float, Float)] {
            add(.generateBox(width: w, height: 0.04, depth: d), chalk, at: [box.x + dx, boardTop + 0.02, box.z + dz])
        }

        // Saucer bases and a cracker for home plate.
        for base in 1...3 {
            add(KitchenProps.plate(unit: saucerUnit, tint: KitchenPalette.ceramic),
                at: F.world(Baseball.basePosition(base), height: boardTop))
        }
        add(.generateBox(width: 3.0, height: 0.35, depth: 3.0, cornerRadius: 0.12), KitchenMaterial.matteFood(Look.cracker),
            at: [0, boardTop + 0.17, 0], yaw: .pi / 4)

        // The cookie mound.
        add(KitchenProps.cookie(unit: cookieUnit), at: F.world(Baseball.fielderHomes[0], height: boardTop), yaw: 0.4)

        // A fence of mugs, handles out: 13 real mugs shoulder to shoulder from foul line to foul line.
        var k = 0
        for degrees in stride(from: -45.0, through: 45.0, by: 7.5) {
            let p = Baseball.polar(Baseball.fenceDistance + 3.5, degrees)
            let mug = KitchenProps.mug(unit: mugUnit, tint: Look.mugs[k % Look.mugs.count])
            add(mug, at: F.world(p, height: placematTop), yaw: .pi / 2 - Float(degrees * .pi / 180))
            k += 1
        }
        KitchenProps.castsShadows(field, false)
        return field
    }

    /// The kitchen round the toy, at true size (1.7 units per cm): a bowl of lemons on a folded tea towel and a
    /// kettle at the edges of the field shot beside the outfield. Placed so that the pitch shot never sees either
    /// (its frame reaches only |x| < 80 at z = -63, the far top corners), so nothing is half in at its edges; in
    /// the field shot the bowl is cut by the left edge and the kettle by the right, under the scoreboard. The old
    /// row of jars along the back is gone: the field shot's top edge cut it in half (the table runs to z = -166 at
    /// the top of that shot), and it only cluttered the top of the frame. Thinned on lower graphics tiers.
    private static func makeProps() -> Entity {
        let props = Entity()
        props.name = "props"
        let u = figureUnit
        let profile = GraphicsSettings.profile
        var placed = 0
        func add(_ build: () -> Entity, _ x: Float, _ z: Float, yaw: Float = 0) {
            defer { placed += 1 }
            guard profile.includesProp(at: placed) else { return }
            let e = build()
            e.position = [x, 0, z]
            if yaw != 0 { e.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
            props.addChild(e)
        }
        add({
            let e = Entity()
            let towel = SpoonBallLook.teaTowel(width: 30, depth: 22, stripe: KitchenPalette.glazes[1])
            towel.orientation = simd_quatf(angle: 0.25, axis: [0, 1, 0])
            e.addChild(towel)
            let bowl = KitchenProps.bowl(unit: u, tint: KitchenPalette.glazes[3])
            bowl.position = [0, 0.5, 0]
            e.addChild(bowl)
            for (k, p) in [SIMD3<Float>(-2.2, 2.0, 0.6), SIMD3<Float>(2.0, 2.4, -0.8)].enumerated() {
                let lemon = KitchenProps.lemon(unit: u * 0.9)
                lemon.position = p * u + [0, 0.5, 0]
                lemon.orientation = simd_quatf(angle: Float(k) * 1.4 + 0.3, axis: [0, 1, 0])
                e.addChild(lemon)
            }
            return e
        }, -94, -52)
        add({ KitchenProps.kettle(unit: u, tint: KitchenPalette.glazes[1]) }, 100, -72, yaw: 2.4)
        KitchenProps.castsShadows(props, false)
        return props
    }

    private static func look(team: Int, mark: Int?) -> Int { team * 100 + (mark ?? -1) + 1 }

    /// `team`'s piece (a salt shaker or a pepper mill, `SpoonBallLook.piece`) with a soft contact shadow, and, for
    /// a player's piece, their mark on a chalk token on the table in front of it. Faces +X.
    private static func piece(team: Int, mark: Int?) -> Piece {
        let kind = SpoonBallPieces.kind(team: team)
        let foot = SpoonBallPieces.footRadius(kind)
        let e = SpoonBallLook.piece(team: team)
        e.addChild(KitchenProps.contactShadow(radius: 1.45 * foot))
        var token: Entity?
        if let mark {
            let t = SpoonBallLook.markToken(colorIndex: mark, distance: foot + 1.3, radius: 1.0)
            t.name = "markToken"
            e.addChild(t)
            token = t
        }
        let body = e.findEntity(named: "body") ?? e
        return Piece(entity: e, body: body, look: look(team: team, mark: mark),
                     height: SpoonBallPieces.height(kind), token: token, bodyScale: body.scale)
    }

    /// Rebuilds `piece` if its team or mark changed, keeping where it stands and whether it shows.
    private func dress(_ piece: inout Piece, team: Int, mark: Int?) {
        guard piece.look != Self.look(team: team, mark: mark) else { return }
        var fresh = Self.piece(team: team, mark: mark)
        fresh.entity.transform = piece.entity.transform
        fresh.entity.isEnabled = piece.entity.isEnabled
        fresh.last = piece.last
        piece.entity.removeFromParent()
        root.addChild(fresh.entity)
        piece = fresh
    }

    private func makeFigures() {
        for home in Baseball.fielderHomes {
            var f = Self.piece(team: 1, mark: nil)
            f.entity.position = Self.ground(home)
            f.last = f.entity.position
            root.addChild(f.entity)
            fielders.append(f)
        }
        for _ in 0..<4 {
            let r = Self.piece(team: 0, mark: nil)
            r.entity.isEnabled = false
            root.addChild(r.entity)
            runners.append(r)
        }
        batter = Self.piece(team: 0, mark: nil)
        batter.entity.position = F.batterSpot
        root.addChild(batter.entity)

        // The wooden spoon: the kit spoon lies along +x with its bowl 8.5 cm out; held 13 cm down the handle, so
        // the bowl's centre is `spoonReach` from the hands. A little chunkier than true, so it reads.
        spoonPivot.position = F.spoonPivot
        let spoon = KitchenProps.woodenSpoon(unit: Self.spoonUnit, tone: .light)
        spoon.position = [13 * Self.spoonUnit, -0.75 * Self.spoonUnit, 0]
        spoon.scale = [1, 1.5, 1.5]
        KitchenProps.castsShadows(spoon, GraphicsSettings.profile.castsKeyShadows)
        spoonPivot.addChild(spoon)
        root.addChild(spoonPivot)

        pointer = ModelEntity(mesh: .generateCone(height: 1.8, radius: 0.95), materials: [KitchenMaterial.unlit(KitchenPalette.chalk)])
        pointer.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])   // point down
        pointer.components.set(DynamicLightShadowComponent(castsShadow: false))
        pointer.isEnabled = false
        root.addChild(pointer)
    }

    private func makeBall() {
        let fruit = KitchenProps.cherryTomato(unit: F.tomatoUnit)
        fruit.position = [0, -1.17 * F.tomatoUnit, 0]   // the fruit's centre on the ball's origin
        KitchenProps.castsShadows(fruit, GraphicsSettings.profile.castsKeyShadows)
        tomato.addChild(fruit)
        ball.addChild(tomato)
        let r = F.ballRadius
        halo.addChild(Self.flatRing(radius: r * 1.55, width: r * 0.34, colour: KitchenPalette.rubber, opacity: 0.7,
                                    upright: true, lift: -0.01))
        halo.addChild(Self.flatRing(radius: r * 1.42, width: r * 0.2, colour: KitchenPalette.chalk, opacity: 0.95,
                                    upright: true, lift: 0))
        halo.components.set(BillboardComponent())
        ball.addChild(halo)
        root.addChild(ball)

        let bead = MeshResource.generateSphere(radius: r * 0.8)
        let count = GraphicsSettings.profile.particles(7)
        for k in 0..<count {
            let fade = 1 - Float(k) / Float(count)
            let e = ModelEntity(mesh: bead, materials: [KitchenMaterial.unlit(KitchenPalette.tomato)])
            e.components.set(OpacityComponent(opacity: 0.1 + 0.5 * fade))
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            e.isEnabled = false
            root.addChild(e)
            trail.append(e)
        }

        shadow = KitchenProps.contactShadow(radius: r * 1.5)
        root.addChild(shadow)
        pitchShadow = KitchenProps.contactShadow(radius: r * 2.1, opacity: 0.55)
        pitchShadow.isEnabled = false
        root.addChild(pitchShadow)

        burst = ModelEntity(mesh: .generateSphere(radius: 1), materials: [KitchenMaterial.unlit(KitchenPalette.butter)])
        burst.components.set(DynamicLightShadowComponent(castsShadow: false))
        burst.isEnabled = false
        root.addChild(burst)
    }

    /// A ring of `radius` in the ground plane (facing up), or standing in the zone plane facing the plate camera
    /// (`upright`), `lift` along its facing.
    private static func flatRing(radius: Float, width: Float, colour: HexColor, opacity: Float, upright: Bool = false,
                                 lift: Float = 0) -> Entity {
        let holder = Entity()
        if let mesh = KitchenMeshes.ring(radius: radius, width: width, segments: 56) {
            let e = ModelEntity(mesh: mesh, materials: [KitchenMaterial.unlit(colour, opacity: opacity)])
            if upright {
                e.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
                e.position = [0, 0, lift]
            } else {
                e.position = [0, lift, 0]
            }
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            holder.addChild(e)
        }
        return holder
    }

    /// The strike zone at the plate (a chalk frame on a dark edge, over a faint chalk pane), the pitcher's target
    /// and the crossing mark.
    private func makeZone() {
        let half = F.zoneScale
        let chalk = KitchenMaterial.unlit(KitchenPalette.chalk)
        let edge = KitchenMaterial.unlit(KitchenPalette.rubber, opacity: 0.7)
        for (bar, material, z) in [(Float(0.36), edge, Float(-0.03)), (Float(0.18), chalk, Float(0))] {
            for (w, h, x, y) in [(2 * half, bar, 0, half), (2 * half, bar, 0, -half), (bar, 2 * half, half, 0),
                                 (bar, 2 * half, -half, 0)] as [(Float, Float, Float, Float)] {
                let e = ModelEntity(mesh: .generateBox(width: w + bar, height: h + bar, depth: 0.06), materials: [material])
                e.position = [x, y, z]
                zoneFrame.addChild(e)
            }
        }
        let pane = ModelEntity(mesh: .generatePlane(width: 2 * half, height: 2 * half),
                               materials: [KitchenMaterial.unlit(KitchenPalette.chalk, opacity: 0.16)])
        pane.position = [0, 0, -0.05]
        zoneFrame.addChild(pane)
        zoneFrame.position = [0, F.zoneY, 0]
        KitchenProps.castsShadows(zoneFrame, false)
        root.addChild(zoneFrame)

        // The "now" pane: butter over the zone, in front of the chalk pane and behind the frame's bars.
        let glow = ModelEntity(mesh: .generatePlane(width: 2 * half, height: 2 * half),
                               materials: [KitchenMaterial.unlit(KitchenPalette.butter, opacity: 0.55)])
        glow.components.set(DynamicLightShadowComponent(castsShadow: false))
        zoneGlow.addChild(glow)
        zoneGlow.position = [0, F.zoneY, -0.04]
        zoneGlow.isEnabled = false
        root.addChild(zoneGlow)

        // The timing frame: a butter line on a dark edge (0.16 on 0.3 world units: over 4 pt on the smallest
        // phone in the batting shot). Each bar is one unit long and scaled to its length every frame.
        let butter = KitchenMaterial.unlit(KitchenPalette.butter)
        let dark = KitchenMaterial.unlit(KitchenPalette.rubber, opacity: 0.6)
        for (holder, upright) in [(timingTop, false), (timingLeft, true), (timingRight, true)] {
            for (bar, material, z) in [(Float(0.3), dark, Float(0)), (Float(0.16), butter, Float(0.02))] {
                let e = ModelEntity(mesh: .generateBox(width: upright ? bar : 1, height: upright ? 1 : bar, depth: 0.04),
                                    materials: [material])
                e.position = [0, 0, z]
                e.components.set(DynamicLightShadowComponent(castsShadow: false))
                holder.addChild(e)
            }
            timingFrame.addChild(holder)
        }
        timingFrame.position = [0, F.zoneY, 0.06]
        timingFrame.isEnabled = false
        root.addChild(timingFrame)

        let dot = ModelEntity(mesh: .generateCylinder(height: 0.05, radius: 0.45),
                              materials: [KitchenMaterial.unlit(KitchenPalette.butter)])
        dot.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])   // face the camera
        dot.components.set(DynamicLightShadowComponent(castsShadow: false))
        aimDot.addChild(dot)
        aimDot.addChild(Self.flatRing(radius: 0.6, width: 0.18, colour: KitchenPalette.rubber, opacity: 0.85,
                                      upright: true, lift: 0.02))
        aimDot.isEnabled = false
        root.addChild(aimDot)

        crossMark.addChild(Self.flatRing(radius: F.ballRadius, width: 0.3, colour: KitchenPalette.rubber, opacity: 0.9,
                                         upright: true, lift: 0.04))
        crossMark.addChild(Self.flatRing(radius: F.ballRadius, width: 0.14, colour: KitchenPalette.tomato, opacity: 1,
                                         upright: true, lift: 0.05))
        crossMark.isEnabled = false
        root.addChild(crossMark)

        // The spoon ring: a butter oval on a dark edge (it reads on the chalk pane and on the board behind), its
        // line drawn in unit radius because the oval is scaled up to the reach (about 2.4 x 1.7 at medium power).
        // On the phone the first, thinner line (0.06 on 0.12) came out about 1 pt wide and was easy to miss.
        spoonRingOval.addChild(Self.flatRing(radius: 1, width: 0.24, colour: KitchenPalette.rubber, opacity: 0.75,
                                             upright: true, lift: 0))
        spoonRingOval.addChild(Self.flatRing(radius: 1, width: 0.14, colour: KitchenPalette.butter, opacity: 1,
                                             upright: true, lift: 0.01))
        spoonRing.addChild(spoonRingOval)
        let sweet = ModelEntity(mesh: .generateCylinder(height: 0.04, radius: 0.22),
                                materials: [KitchenMaterial.unlit(KitchenPalette.butter)])
        sweet.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])   // face the camera
        sweet.components.set(DynamicLightShadowComponent(castsShadow: false))
        spoonDot.addChild(sweet)
        spoonDot.addChild(Self.flatRing(radius: 0.3, width: 0.1, colour: KitchenPalette.rubber, opacity: 0.85,
                                        upright: true, lift: 0.01))
        spoonRing.addChild(spoonDot)
        spoonRing.isEnabled = false
        root.addChild(spoonRing)
    }

    /// The glove's timing rings (unit radius, scaled each frame): a dark edge under a butter line, so they read on
    /// wood, linen and stone; and the rings of light.
    private func makeRings() {
        for (holder, closed) in [(gloveRing, true), (gloveApproach, false)] {
            let width: Float = closed ? 0.09 : 0.07
            holder.addChild(Self.flatRing(radius: 1, width: width * 1.9, colour: KitchenPalette.rubber,
                                          opacity: closed ? 0.45 : 0.6, lift: 0.02))
            holder.addChild(Self.flatRing(radius: 1, width: width, colour: closed ? KitchenPalette.chalk : KitchenPalette.butter,
                                          opacity: 1, lift: 0.04))
            holder.isEnabled = false
            root.addChild(holder)
        }
        shock.addChild(Self.flatRing(radius: 1, width: 0.16, colour: KitchenPalette.butter, opacity: 1, lift: 0.06))
        shock.isEnabled = false
        root.addChild(shock)

        contactShockButter = Self.flatRing(radius: 1, width: 0.16, colour: KitchenPalette.butter, opacity: 1, upright: true)
        contactShockChalk = Self.flatRing(radius: 1, width: 0.12, colour: KitchenPalette.chalk, opacity: 1, upright: true)
        contactShock.addChild(contactShockButter)
        contactShock.addChild(contactShockChalk)
        contactShock.isEnabled = false
        root.addChild(contactShock)
    }

    // MARK: Per frame

    func update(client: BaseballClient, now: Double, delta: Double) {
        guard let view = client.view else { return }
        time += delta
        updateCamera(client: client, now: now, delta: delta)
        let battingSide = view.battingTeam, fieldingSide = view.pitchingTeam
        let pitcherMark = colorIndex(of: view.pitcher), batterMark = colorIndex(of: view.batter)
        for i in fielders.indices {
            dress(&fielders[i], team: fieldingSide, mark: i == 0 ? pitcherMark : nil)
        }
        for i in runners.indices { dress(&runners[i], team: battingSide, mark: nil) }
        dress(&batter, team: battingSide, mark: batterMark)

        let hit = view.phase == .play ? view.hit : nil
        let chance = view.phase == .play && hit == nil ? view.chance : nil
        let playTime = client.playTime(at: now)
        let pitchTime = client.pitchTime(at: now)

        let mode = ballMode(client: client, view: view, hit: hit, chance: chance, now: now, playTime: playTime,
                            pitchTime: pitchTime)
        let ballPosition = updateBall(mode, view: view, client: client, now: now, playTime: playTime, delta: delta)
        updateFielders(view: view, hit: hit, chance: chance, playTime: playTime, pitchTime: pitchTime,
                       ball: ballPosition, delta: delta)
        updateRunners(view: view, hit: hit, chance: chance, playTime: playTime)
        updateBatter(client: client, view: view, now: now, playTime: playTime, pitchTime: pitchTime)
        updateZone(client: client, view: view, hit: hit, chance: chance, now: now, pitchTime: pitchTime)
        updateRings(client: client, view: view, hit: hit, chance: chance, now: now, playTime: playTime,
                    pitchTime: pitchTime)
        updatePointer(client: client, view: view)
    }

    private func colorIndex(of id: PlayerID?) -> Int? {
        guard let id else { return nil }
        return players.first { $0.id == id }?.colorIndex
    }

    // MARK: Camera

    /// Moves the camera toward the shot this phone wants (`SpoonBallFraming.shotKind`).
    private func updateCamera(client: BaseballClient, now: Double, delta: Double) {
        let kind = F.shotKind(for: client, at: now)
        rig.follow(kind, dt: delta, cut: !rigPlaced || UIAccessibility.isReduceMotionEnabled)
        rigPlaced = true
        if abs(camera.camera.fieldOfViewInDegrees - rig.fieldOfView) > 0.001 {
            camera.camera.fieldOfViewInDegrees = rig.fieldOfView
        }
        camera.look(at: rig.look, from: rig.eye, relativeTo: nil)
    }

    // MARK: Figures

    /// Fielders at their spots or running a play out, facing the ball; the pitcher rocks through the wind-up;
    /// a fielder diving for a chance stretches out; the catcher crouches behind the plate, always.
    private func updateFielders(view: Baseball.PublicView, hit: Baseball.HitRecord?, chance: Baseball.FieldChance?,
                                playTime: Double, pitchTime: Double, ball: SIMD3<Float>?, delta: Double) {
        let ballField = ball.map { Vec2(Double($0.x), -Double($0.z)) }
        let playing = view.phase == .play
        for i in fielders.indices {
            let piece = fielders[i]
            let p = playing ? Baseball.fielderPosition(i, hit: hit, chance: chance, at: playTime) : Baseball.fielderHomes[i]
            let ground = Self.ground(p)
            piece.entity.position = ground
            if i == 1 {
                // The crouch: the body squashed to `catcherCrouch` of its height (set again after a rebuild).
                let crouched = piece.bodyScale * SIMD3<Float>(1, F.catcherCrouch, 1)
                if simd_distance(piece.body.scale, crouched) > 0.0001 { piece.body.scale = crouched }
            }
            // Face the ball while it's live, home plate otherwise.
            let target = playing ? (ballField ?? .zero) : Vec2.zero
            Self.face(piece.entity, along: target - p)
            let moved = simd_distance(ground, piece.last)
            fielders[i].last = ground
            let running = delta > 0 && Double(moved) / delta > 2
            var bob: Float = running ? abs(sin(Float(time) * 15)) * 0.5 : 0
            var lean: Float = running ? 0.14 : i == 1 ? 0.1 : 0
            if let c = chance ?? hit?.chance, c.fielder == i, c.dive {
                // A dive: stretch out through the moment the ball arrives, then lie there a beat.
                let d = playTime - c.time
                if d > -0.3 {
                    lean = 1.15 * Float(min(1, (d + 0.3) / 0.25))
                    bob = 0
                }
            }
            if i == 0, view.phase == .pitch {
                // The wind-up: rock back, then forward through the release.
                let u = pitchTime / Baseball.windup
                if u < 1 {
                    lean = u < 0.7 ? -0.35 * Float(sin(u / 0.7 * .pi / 2)) : -0.35 + 0.8 * Float((u - 0.7) / 0.3)
                } else {
                    lean = Float(max(0, 0.45 - (u - 1) * 1.2))
                }
                bob = 0
            }
            piece.body.position = [0, bob, 0]
            piece.body.orientation = simd_quatf(angle: -lean, axis: [0, 0, 1])
        }
        // The pitcher's mark token lies on the board just past the cookie mound's edge: keep it on the surface.
        if let token = fielders.first?.token, let pitcher = fielders.first?.entity {
            let at = pitcher.position + pitcher.orientation.act(SIMD3<Float>(token.position.x, 0, 0))
            let y = Self.groundHeight(x: at.x, z: at.z) - pitcher.position.y
            if abs(token.position.y - y) > 0.001 { token.position.y = y }
        }
    }

    /// Runners on their bases, breaking for the next one while a fielding chance is open, or running the
    /// settled play out (an out fades away).
    private func updateRunners(view: Baseball.PublicView, hit: Baseball.HitRecord?, chance: Baseball.FieldChance?,
                               playTime: Double) {
        var used = 0
        // The batter is still in the box finishing the swing for a moment before running.
        let batterRuns = playTime >= 0.35
        func place(_ s: Double, visible: Bool) {
            guard used < runners.count else { return }
            let r = runners[used].entity
            used += 1
            Self.setEnabled(r, visible && s < 4)
            r.position = Self.ground(Baseball.basePath(s))
            Self.face(r, along: Baseball.basePath(min(s + 0.05, 4)) - Baseball.basePath(s))
        }
        if let hit {
            for start in 0..<4 {
                let end = hit.runners[start]
                guard end >= 0 else { continue }
                let (s, out) = Baseball.runner(start: start, end: end, hit: hit, at: playTime)
                place(s, visible: !out && (start != 0 || batterRuns))
            }
        } else if chance != nil {
            place(Baseball.pendingRunner(start: 0, at: playTime), visible: batterRuns)
            for base in 1...3 where view.hasRunner(on: base) {
                place(Baseball.pendingRunner(start: base, at: playTime), visible: true)
            }
        } else if view.phase != .switchSides && view.phase != .over {
            for base in 1...3 where view.hasRunner(on: base) {
                // Off the bag toward the next one, beside (not in front of) the fielder there.
                place(Double(base) + Baseball.leadOff(base: base), visible: true)
            }
        }
        for i in used..<runners.count { Self.setEnabled(runners[i].entity, false) }
    }

    /// The batter's spoon ring as this phone knows it: my own live aim and the power loaded so far (or the swing
    /// I sent), anyone's swing once the call is in, or nil when it isn't known here (someone else's aim before they
    /// swing). A swing from a phone that only tapped (no `x`) was aimed right at the ball.
    private func spoonAim(client: BaseballClient, view: Baseball.PublicView, now: Double) -> (aim: Vec2, power: Double)? {
        func aim(of swing: Baseball.Swing) -> (Vec2, Double) {
            guard let x = swing.x else { return (Vec2(view.pitch?.x ?? 0, view.pitch?.y ?? 0), swing.power) }
            return (Vec2(x, swing.height), swing.power)
        }
        if view.batter == client.me, view.phase == .aim || view.phase == .pitch || view.phase == .play {
            if let mine = client.mySwing { return aim(of: mine) }
            if view.phase != .play { return (client.batAim, client.livePower(at: now)) }
        }
        if view.phase == .play, let swing = view.swing { return aim(of: swing) }
        return nil
    }

    /// The batter in the box: holds the spoon out level to the middle of their spoon ring (lining the swing up),
    /// cocks it back over the shoulder as the swing loads (my own hold, or as the pitch comes in, so the spoon is
    /// out of the ball's way by the time it arrives), then swings level through the ring. Hidden once the ball is
    /// in play (they are a runner then).
    private func updateBatter(client: BaseballClient, view: Baseball.PublicView, now: Double, playTime: Double,
                              pitchTime: Double) {
        let inPlay = view.phase == .play && (view.hit != nil || view.chance != nil)
        let atBat = (view.phase == .aim || view.phase == .pitch || view.phase == .play) && !inPlay
        // The batter's own swing carries on through the first moments of the play (they become a runner after).
        let showSpoon = atBat || (inPlay && playTime < 0.35)
        Self.setEnabled(batter.entity, showSpoon)
        Self.setEnabled(spoonPivot, showSpoon)
        guard showSpoon else { return }
        batter.entity.position = F.batterSpot
        let turn = simd_quatf(angle: F.batterTurn, axis: [0, 1, 0])
        batter.entity.orientation = turn
        // The batter's mark lies on the board beside the box, where this shot can see it (it changes sides
        // halfway through the camera's move): the token is the piece's child, so undo the turn.
        if let token = batter.token {
            let offset = rig.behindPlate > 0.5 ? F.batterTokenOffsetBehindPlate : F.batterTokenOffset
            let local = turn.inverse.act(offset)
            if simd_distance(token.position, local) > 0.001 { token.position = local }
        }

        var progress: Double?
        var load: Float = 0
        let mine = view.batter == client.me
        if mine, let at = client.mySwingAt {
            progress = Self.swingAtTap + (now - at) / Self.swingSeconds
        } else if view.phase == .play, view.swing != nil {
            progress = Self.swingAtTap + playTime / Self.swingSeconds
        } else {
            if view.phase == .pitch, let pitch = view.pitch {
                // Drawing back as the ball comes in: a readable count-in, and the spoon leaves the zone clear.
                let c = Baseball.ringClosure(pitch, at: pitchTime)
                load = Float(min(max((c - 0.2) / 0.5, 0), 1))
            }
            if mine, let power = client.chargePower(at: now) {
                // My own hold: back at once, further the more it has loaded.
                load = max(load, 0.45 + 0.55 * Float(power))
            }
        }
        // The hands follow the ring (the middle of the zone when this phone doesn't know the aim yet), so the
        // level spoon's bowl sits on it.
        let known = spoonAim(client: client, view: view, now: now)
        let pivot = F.spoonPivot(aim: known?.aim ?? .zero)
        if simd_distance(spoonPivot.position, pivot) > 0.0001 { spoonPivot.position = pivot }
        let eased = load * load * (3 - 2 * load)
        let restYaw = (F.spoonRestYaw - 0.3) * eased
        let restTilt = (F.spoonRestTilt + 0.2) * eased
        let yaw: Float, tilt: Float
        var lean: Float = -0.16 * eased
        if let progress {
            let p = Float(min(max(progress, 0), 1))
            let cocked = F.spoonRestYaw - 0.3
            yaw = p <= 0.42 ? cocked * (1 - p / 0.42) : (p - 0.42) / 0.58 * 2.2
            tilt = p < 0.45 ? (F.spoonRestTilt + 0.2) * (1 - p / 0.45) : 0.7 * (p - 0.45) / 0.55
            lean = 0.18 * Float(sin(Double(p) * .pi))
        } else {
            yaw = restYaw
            tilt = restTilt
        }
        spoonPivot.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: tilt, axis: [0, 0, 1])
        batter.body.orientation = simd_quatf(angle: -lean, axis: [0, 0, 1])
    }

    /// The pointer over my figurine (the batter or the pitcher), in my colour, bobbing gently.
    private func updatePointer(client: BaseballClient, view: Baseball.PublicView) {
        var over: Entity?
        // Not in the behind-the-plate shot: the batter fills the left of the frame there, and the pointer would be
        // a 50 pt cone hanging over the third baseman.
        if view.batter == client.me, batter.entity.isEnabled, rig.behindPlate < 0.5 { over = batter.entity }
        if view.pitcher == client.me, view.phase == .aim || view.phase == .pitch { over = fielders.first?.entity }
        Self.setEnabled(pointer, over != nil && !view.finished)
        guard let over else { return }
        if let index = colorIndex(of: client.me), index != pointerColour {
            pointer.model?.materials = [KitchenMaterial.unlit(PlayerTint(index: index).hex)]
            pointerColour = index
        }
        let height = over === batter.entity ? batter.height : fielders.first?.height ?? F.figureHeight
        pointer.position = over.position + [0, height + 2.0 + Float(sin(time * 4)) * 0.3, 0]
    }

    // MARK: Ball

    /// What the tomato is doing this frame.
    private enum BallMode {
        case hidden
        case inHand(SIMD3<Float>)
        case pitch(Baseball.PitchRecord, time: Double)
        /// My hit, before the host's play arrives: off the spoon along the preview line.
        case preview(Baseball.BattedBall, contact: SIMD3<Float>, since: Double)
        case play(Baseball.HitRecord, time: Double, contact: SIMD3<Float>)
        case chance(Baseball.FieldChance, time: Double, contact: SIMD3<Float>)
        /// A take or a miss: on past the plate into the catcher's mitt.
        case toMitt(SIMD3<Float>, time: Double)
        case foul(SIMD3<Float>, side: Float, time: Double)
    }

    private func ballMode(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                          chance: Baseball.FieldChance?, now: Double, playTime: Double, pitchTime: Double) -> BallMode {
        switch view.phase {
        case .aim:
            return .inHand(F.handSpot)
        case .pitch:
            guard let pitch = view.pitch else { return .hidden }
            if client.myContact != nil, let at = client.mySwingAt, let preview = client.myPreview {
                return .preview(preview, contact: Self.contactPoint(pitch), since: now - at)
            }
            return .pitch(pitch, time: pitchTime)
        case .play:
            guard let pitch = view.pitch else { return .hidden }
            let contact = Self.contactPoint(pitch)
            if let hit { return .play(hit, time: playTime, contact: contact) }
            if let chance { return .chance(chance, time: playTime, contact: contact) }
            if view.call == .foul {
                let early = (view.swing?.time ?? pitch.plateTime) < pitch.plateTime
                return .foul(contact, side: early ? -1 : 1, time: playTime)
            }
            return .toMitt(contact, time: playTime)
        case .switchSides, .over:
            return .hidden
        }
    }

    /// Where the pitch meets the plate (and the spoon).
    private static func contactPoint(_ pitch: Baseball.PitchRecord) -> SIMD3<Float> {
        F.pitchWorld(Baseball.PitchPoint(x: pitch.x, y: pitch.y, depth: 1, released: true))
    }

    /// A ball-in-play point (field position and height above the ground) in the world, eased out of the contact
    /// point over its first 0.3 s so the ball leaves the spoon where the spoon met it.
    private static func inPlay(_ p: Vec2, _ h: Double, t: Double, contact: SIMD3<Float>) -> SIMD3<Float> {
        let w = F.world(p, height: 0)
        var point = SIMD3<Float>(w.x, groundHeight(x: w.x, z: w.z) + F.ballRadius + Float(max(h, 0)) * F.flightHeightScale, w.z)
        let blend = max(0, 1 - Float(t) / 0.3)
        if blend > 0 {
            let start = SIMD3<Float>(0, groundHeight(x: 0, z: 0) + F.ballRadius + F.flightHeightScale, 0)
            point += (contact - start) * blend * blend
        }
        return point
    }

    /// The ball's position `ago` seconds before now in `mode` (nil: not out yet, or hidden).
    private func ballAt(_ mode: BallMode, ago: Double) -> SIMD3<Float>? {
        switch mode {
        case .hidden:
            return nil
        case .inHand(let p):
            return ago == 0 ? p : nil
        case let .pitch(pitch, time):
            let point = Baseball.pitchPoint(pitch, at: time - ago)
            guard point.released || ago == 0 else { return nil }
            return F.drawnPitch(point)
        case let .preview(ballLine, contact, since):
            let t = since - ago
            guard t >= 0 else { return ago == 0 ? contact : nil }
            let (p, h) = Baseball.previewFlight(ballLine, at: t)
            return Self.inPlay(p, h, t: t, contact: contact)
        case let .play(hit, time, contact):
            let t = time - ago
            guard t >= 0 else { return nil }
            let (p, h) = Baseball.ballInPlay(hit, at: t)
            return Self.inPlay(p, h, t: t, contact: contact)
        case let .chance(chance, time, contact):
            let t = time - ago
            guard t >= 0 else { return nil }
            if t <= chance.time {
                let (p, h) = Baseball.ballToGlove(chance, at: t)
                return Self.inPlay(p, h, t: t, contact: contact)
            }
            // At the glove, waiting for the call: a little juggle.
            let juggle = Baseball.gloveHeight + 0.6 * abs(sin((t - chance.time) * 9))
            return Self.inPlay(chance.point, juggle, t: t, contact: contact)
        case let .toMitt(plate, time):
            let t = time - ago
            guard t >= 0 else { return nil }
            let u = min(1, Float(t) / 0.3)
            guard u < 1 || ago == 0 else { return nil }
            return plate + (F.mitt - plate) * u
        case let .foul(plate, side, time):
            let t = Float(max(0, time - ago))
            // Popped up and off to the side, out of the picture (never back at the batting camera, 15 behind).
            return SIMD3<Float>(plate.x + side * 14 * t, plate.y + 11 * t - 7 * t * t, plate.z + 4 * t)
        }
    }

    /// Places the tomato, its trail, shadow and the contact burst; returns its position (nil when hidden).
    private func updateBall(_ mode: BallMode, view: Baseball.PublicView, client: BaseballClient, now: Double,
                            playTime: Double, delta: Double) -> SIMD3<Float>? {
        var visible = true
        if case .toMitt(_, let t) = mode, t >= 0.3 { visible = false }
        let position = visible ? ballAt(mode, ago: 0) : nil
        // A released pitch casts the firm pitch shadow; everything else the soft contact one.
        var pitched = false
        if case let .pitch(pitch, t) = mode { pitched = Baseball.pitchPoint(pitch, at: t).released }
        Self.setEnabled(ball, position != nil)
        // The ring round the tomato is for following it in flight; held in the pitcher's hand it stays off.
        var held = false
        if case .inHand = mode { held = true }
        if case let .pitch(pitch, t) = mode, !Baseball.pitchPoint(pitch, at: t).released { held = true }
        Self.setEnabled(halo, !held)
        Self.setEnabled(shadow, position != nil && !pitched)
        Self.setEnabled(pitchShadow, position != nil && pitched)
        var moving = false
        if let position {
            ball.position = position
            let boost = F.ballScale(distance: simd_distance(position, rig.eye), behindPlate: rig.behindPlate)
            // A quick squash the moment the spoon meets it.
            var squash = SIMD3<Float>(1, 1, 1)
            if let age = contactAge(view: view, client: client, now: now, playTime: playTime), age < 0.1 {
                squash = [1.18, 0.82, 1.18]
            }
            ball.scale = squash * boost
            if let before = ballAt(mode, ago: 0.03) { moving = simd_distance(before, position) > 0.02 }
            if moving {
                spin = (spin + Float(delta) * 14).truncatingRemainder(dividingBy: 2 * .pi)
                tomato.orientation = simd_quatf(angle: spin, axis: [1, 0, 0])
            }
            let ground = Self.groundHeight(x: position.x, z: position.z)
            if pitched {
                // Straight down under the ball (the key light's own shadow falls off to the side), so at the moment
                // it sits on the plate. Over the cracker (a square of 3 turned 45 degrees) it
                // rides just above the cracker and the "now" disc.
                let onCracker = abs(position.x) + abs(position.z) <= Self.crackerHalfDiagonal
                pitchShadow.position = [position.x, onCracker ? Self.boardTop + 0.39 : ground + 0.03, position.z]
                if abs(pitchShadow.scale.x - boost) > 0.001 { pitchShadow.scale = [boost, 1, boost] }
            } else {
                shadow.position = [position.x, ground + 0.03, position.z]
                KitchenProps.settleContactShadow(shadow, height: max(0, position.y - ground - F.ballRadius), unit: Self.figureUnit)
            }
        }
        // The trail: beads where the ball was, smaller and fainter the older they are, only while it flies.
        var lastBead = position ?? .zero
        // A pitch leaves no beads until it is well clear of the pitcher (a third of the way in), so nothing
        // see-through is ever drawn over the pitcher's piece.
        var trailFrom: Double?
        if case let .pitch(pitch, t) = mode { trailFrom = t - Baseball.windup - pitch.flight / 3 }
        for (k, bead) in trail.enumerated() {
            let ago = Double(k + 1) * Self.trailStep
            guard moving, trailFrom.map({ ago <= $0 }) ?? true, let p = ballAt(mode, ago: ago),
                  simd_distance(p, lastBead) < 14 else {
                Self.setEnabled(bead, false)
                continue
            }
            Self.setEnabled(bead, true)
            bead.position = p
            let size = F.ballScale(distance: simd_distance(p, rig.eye), behindPlate: rig.behindPlate) * (1 - 0.09 * Float(k + 1))
            bead.scale = [size, size, size]
            lastBead = p
        }

        // The contact burst at the plate: at once on my phone, when the play arrives on everyone else's.
        if let age = contactAge(view: view, client: client, now: now, playTime: playTime), age < 0.35,
           let pitch = view.pitch {
            Self.setEnabled(burst, true)
            let quality = Float(view.contact ?? Int((client.myContact?.quality ?? 0.5) * 100)) / 100
            // Smaller in the batting shot, like the ball: from 15 away a full burst would fill the zone.
            let r = Float(age / 0.35) * (1.4 + 2.6 * quality) * F.ballScale(distance: 0, behindPlate: rig.behindPlate)
            burst.scale = [r, r, r]
            burst.position = Self.contactPoint(pitch)
            burst.components.set(OpacityComponent(opacity: 0.7 * (1 - Float(age / 0.35))))
        } else {
            Self.setEnabled(burst, false)
        }
        return position
    }

    /// Seconds since the spoon met the ball (my own release, or the play's arrival for everyone else), or nil.
    private func contactAge(view: Baseball.PublicView, client: BaseballClient, now: Double, playTime: Double) -> Double? {
        if client.myContact != nil, let at = client.mySwingAt { return now - at }
        if view.phase == .play, view.contact != nil { return playTime }
        return nil
    }

    // MARK: Zone and rings

    /// The zone frame while a pitch is up; the pitcher's target (theirs while aiming and in flight, everyone's
    /// once the call is in); and where the pitch crossed, once it has.
    private func updateZone(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                            chance: Baseball.FieldChance?, now: Double, pitchTime: Double) {
        let callShowing = view.phase == .play && hit == nil && chance == nil
        Self.setEnabled(zoneFrame, view.phase == .aim || view.phase == .pitch || callShowing)
        var aim: Vec2?
        if view.pitcher == client.me {
            if view.phase == .aim { aim = client.aimTarget }
            if view.phase == .pitch, let pitch = view.pitch { aim = Vec2(pitch.aimX, pitch.aimY) }
        }
        if callShowing, let pitch = view.pitch { aim = Vec2(pitch.aimX, pitch.aimY) }
        Self.setEnabled(aimDot, aim != nil)
        if let aim {
            aimDot.position = [Float(aim.x) * F.zoneScale, F.zoneY + Float(aim.y) * F.zoneScale, 0.08]
        }
        var crossed: Vec2?
        if let pitch = view.pitch {
            if callShowing && view.swing == nil { crossed = Vec2(pitch.x, pitch.y) }
            if view.phase == .pitch, client.myContact == nil, Baseball.ringClosure(pitch, at: pitchTime) >= 1 {
                crossed = Vec2(pitch.x, pitch.y)
            }
        }
        Self.setEnabled(crossMark, crossed != nil)
        if let crossed {
            crossMark.position = [Float(crossed.x) * F.zoneScale, F.zoneY + Float(crossed.y) * F.zoneScale, 0.1]
            // The ball's own size in this shot.
            let size = F.ballScale(distance: 0, behindPlate: rig.behindPlate)
            if abs(crossMark.scale.x - size) > 0.001 { crossMark.scale = [size, size, 1] }
        }

        // The spoon ring: mine while I bat (it follows my thumb and shrinks as my swing loads), everyone's once the
        // call is in.
        let ring = zoneFrame.isEnabled ? spoonAim(client: client, view: view, now: now) : nil
        Self.setEnabled(spoonRing, ring != nil)
        if let ring {
            let p = F.aimWorld(ring.aim)
            if simd_distance(spoonRing.position, p) > 0.0001 { spoonRing.position = p }
            let r = F.aimRadii(power: ring.power)
            let scale = SIMD3<Float>(r.x, r.y, 1)
            if simd_distance(spoonRingOval.scale, scale) > 0.0001 { spoonRingOval.scale = scale }
        }

        // The timing frame closes on the zone until the ball is past (or I have swung), and the zone lights up
        // butter at the moment to let go.
        var closing: Double?
        var glow: Float = 0
        if view.phase == .pitch, let pitch = view.pitch, client.mySwing == nil {
            let c = Baseball.ringClosure(pitch, at: pitchTime)
            if c >= 0, c < 1.15 { closing = c }
            if c >= 0 { glow = F.zoneGlow(closure: c, flight: pitch.flight) }
        }
        Self.setEnabled(timingFrame, closing != nil)
        if let c = closing {
            let half = F.timingFrameHalf(closure: c)
            // The sides run from the top bar down to the zone frame's bottom, or to the board while the frame is
            // still wider than the board is near.
            let bottom = max(-half, F.boardTop + 0.1 - F.zoneY)
            timingTop.position = [0, half, 0]
            timingTop.scale = [2 * half + 0.3, 1, 1]
            for (side, x) in [(timingLeft, -half), (timingRight, half)] {
                side.position = [x, (half + bottom) / 2, 0]
                side.scale = [1, half - bottom, 1]
            }
            let opacity = c <= 1 ? 0.35 + 0.65 * Float(c) : max(0, 1 - Float(c - 1) / 0.15)
            timingFrame.components.set(OpacityComponent(opacity: opacity))
        }
        Self.setEnabled(zoneGlow, glow > 0.01)
        if glow > 0.01 { zoneGlow.components.set(OpacityComponent(opacity: glow)) }
    }

    /// The glove's timing ring during a fielding chance, and the rings of light that spread on contact and on a
    /// catch.
    private func updateRings(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                             chance: Baseball.FieldChance?, now: Double, playTime: Double, pitchTime: Double) {
        // The glove spot: from the start of the play to just after the ball arrives.
        let glove = chance ?? hit?.chance
        var gloveClosure: Double?
        if let glove, view.phase == .play, playTime < glove.time + glove.window + 0.25 {
            gloveClosure = playTime / max(glove.time, 0.01)
        }
        Self.setEnabled(gloveRing, gloveClosure != nil)
        Self.setEnabled(gloveApproach, gloveClosure.map { $0 < 1.1 } ?? false)
        if let glove, let c = gloveClosure {
            let w = F.world(glove.point, height: 0)
            let at = SIMD3<Float>(w.x, Self.groundHeight(x: w.x, z: w.z), w.z)
            gloveRing.position = at
            gloveRing.scale = [Self.gloveRingRadius, 1, Self.gloveRingRadius]
            gloveApproach.position = at
            let r = F.ringRadius(closure: c, base: Self.gloveRingRadius)
            gloveApproach.scale = [r, 1, r]
            gloveApproach.components.set(OpacityComponent(opacity: c <= 1 ? 0.4 + 0.6 * Float(c) : max(0, 1 - Float(c - 1) / 0.1)))
        }

        // The ring of light at the point of contact (Perfect butter, Good chalk), facing the plate camera.
        var struck: (age: Double, butter: Bool)?
        if let age = contactAge(view: view, client: client, now: now, playTime: playTime), age < 0.45,
           let pitch = view.pitch {
            let grade = client.myContact?.grade ?? view.swing.flatMap { Baseball.contact(pitch: pitch, swing: $0)?.grade }
            if grade == .perfect || grade == .good { struck = (age, grade == .perfect) }
        }
        Self.setEnabled(contactShock, struck != nil)
        if let struck, let pitch = view.pitch {
            let u = Float(struck.age / 0.45)
            let r = F.contactRingRadius * (1 + 1.6 * u)
            contactShock.position = Self.contactPoint(pitch) + [0, 0, 0.2]
            contactShock.scale = [r, r, 1]
            contactShock.components.set(OpacityComponent(opacity: 1 - u))
            Self.setEnabled(contactShockButter, struck.butter)
            Self.setEnabled(contactShockChalk, !struck.butter)
        }

        // The ring of light on the table at the glove, on a catch.
        var caught: (centre: SIMD3<Float>, age: Double)?
        if let glove, let made = client.myCatchMade, made, let at = client.myCatchAt, now - at < 0.45 {
            let w = F.world(glove.point, height: 0)
            caught = (SIMD3<Float>(w.x, Self.groundHeight(x: w.x, z: w.z), w.z), now - at)
        } else if let hit, let glove = hit.chance, hit.fielded == true, client.myCatch == nil,
                  playTime >= glove.time, playTime - glove.time < 0.45 {
            let w = F.world(glove.point, height: 0)
            caught = (SIMD3<Float>(w.x, Self.groundHeight(x: w.x, z: w.z), w.z), playTime - glove.time)
        }
        Self.setEnabled(shock, caught != nil)
        if let caught {
            let u = Float(caught.age / 0.45)
            let r = Self.gloveRingRadius * (1 + 1.6 * u)
            shock.position = caught.centre
            shock.scale = [r, 1, r]
            shock.components.set(OpacityComponent(opacity: 1 - u))
        }
    }

    // MARK: Mapping

    /// A field point standing on whatever is there: the cookie mound, the cutting board or the linen.
    static func ground(_ p: Vec2) -> SIMD3<Float> {
        let w = F.world(p, height: 0)
        return [w.x, groundHeight(x: w.x, z: w.z), w.z]
    }

    /// The table's surface height at world (x, z).
    static func groundHeight(x: Float, z: Float) -> Float {
        let mound = F.world(Baseball.fielderHomes[0], height: 0)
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

    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }
}
#endif
