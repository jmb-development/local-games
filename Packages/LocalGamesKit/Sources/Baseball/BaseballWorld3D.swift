#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The tabletop diamond in RealityKit, drawn every display frame from `BaseballClient` (the latest view plus this
/// phone's arrival times). A toy on a real kitchen counter (docs/ART_DIRECTION.md, the Kickabout recipe), and
/// every part of the field is a thing from that counter doing a job: the infield is a bread board (juice groove
/// and all) with its lines dusted in flour, on a blue gingham cloth whose woven tapes are the foul lines; the
/// bases are small dinner plates, home plate a bigger one, the mound a cookie; the strike zone is a square cookie
/// cutter stood across the plate; the catcher holds an oven mitt; the outfield wall is a bar of chocolate stood
/// on edge, ended by two utensil crocks for foul poles, with a loaf of bread beyond it; and behind it all the
/// counter meets a tiled back wall. The players are small toy people (`SpoonBallFigure`, built in
/// `SpoonBallLook.figure`): a cap whose brim points where they look, a torso in the team colour (the Basils with a
/// cream band), oven mitts on the fielders; posed every frame by turning their joints (running, reaching,
/// throwing, crouching behind the plate); the batter swings a wooden spoon at a cherry tomato with both hands.
/// Team red and green stay the only saturated colours.
///
/// Camera: the shots in `SpoonBallFraming` (worked out there). While a pitch is aimed and thrown, the batter and
/// everyone watching see the strike-zone view: behind the plate, over the crouching catcher, straight out at the
/// pitcher through the cutter; the pitcher's own phone has a raised view from behind the plate; once the ball is
/// in play, the camera follows the ball and the fielder going for it, low, then eases out to the diamond
/// or the whole field for the throw and the runners (`SpoonBallFraming.aim`). Moves are a critically damped
/// glide (`SpoonBallCamera`); under Reduce Motion the fixed shots only (the high field shot, the chase shot on a
/// deep catch, the diamond for a throw), cut to.
///
/// Reading the play: the tomato comes straight at the batting camera and grows; from a third of the way in, a
/// chalk ring on the zone plane sits at the ball's current spot and closes to the ball's size exactly as it
/// crosses (butter at the moment to let go, when the cutter's hairline lights too), with a chalk pip on the
/// ball's middle. The batter's aim is drawn as the spoon's bowl on the zone (`SpoonBallSpoonMark`: the rules'
/// reach oval exactly, so the pip inside it is a hit in time; it shrinks as the swing loads, its sweet spot filled
/// deeper, a short neck toward the batter), and the batter's rigid wooden spoon lines up through it
/// (`SpoonBallSwing`: the hands ride to the bowl's height and the batter steps in for a far one; the spoon never
/// changes length). A hit lights the part of the spoon it met (sweet spot, bowl, tip or handle end). After a miss,
/// a foul or a take, the bowl dims where it was, a tomato print with the pip shows where the ball's middle crossed
/// and, if that was outside the bowl, a chalk line runs from the bowl's edge to it. The pitcher's target is a
/// butter sight the dotted preview runs into. A take or a miss lands in the oven mitt with a pop; a home run
/// spreads a ring on the cloth where it lands. The chocolate wall never moves: it is the rules' fence, so nothing
/// ever knocks it.
///
/// World mapping: field coordinates (home at the origin, +y out to centre field) sit at `(x, height, -y)`.
/// Everything static is built once in `setUp`; nothing is created per frame.
struct BaseballWorld3DView: View {
    let client: BaseballClient
    let clock: SystemClock
    let players: [PlayerInfo]
    /// The feel's watch (`SpoonBallFeelWatch`): the scene steps it each frame; the view's haptics, the field calls
    /// and the tap to skip a celebration read it.
    let feel: SpoonBallFeelWatch
    @State private var scene = SpoonBallScene()

    var body: some View {
        let scene = self.scene, client = self.client, clock = self.clock, feel = self.feel
        RealityView { [scene] content in
            content.camera = .virtual
            // The surfaces' textures first, worked out off the main thread (the kitchen wall shows meanwhile).
            await SpoonBallLook.prewarmSurfaces()
            // Both teams' people built before the first frame, so the field fills without a hitch.
            scene.players = players
            if let view = client.view { await ToyFigureLook.prewarm(scene.peopleRequests(view: view)) }
            scene.setUp()
            content.add(scene.root)
            scene.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak scene] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated {
                    guard let scene else { return }
                    scene.update(client: client, feel: feel, now: clock.now(), delta: delta)
                }
            }
        } update: { _ in
            scene.players = players
        }
        // iPad: the view's shape, so a squarer screen widens the camera (`SpoonBallNarrowScreen`).
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            scene.viewSize = SIMD2(Float(size.width), Float(size.height))
        }
        .background(SpoonBallScene.backdrop)
    }
}

/// Owns the entities and moves them each frame.
@MainActor
final class SpoonBallScene {
    typealias F = SpoonBallFraming
    typealias Layer = SpoonBallLayers

    /// The SwiftUI backdrop behind the RealityView (the kitchen wall), so letterboxing never flashes.
    static let backdrop = KitchenPalette.wall.color

    // MARK: Sizes

    static let figureUnit = F.figureUnit
    static let boardTop = F.boardTop
    static let placematTop = F.placematTop
    /// The cookie mound (`SpoonBallMound`): its top, where the pitcher stands, and its radius.
    static let moundTop: Float = F.moundTop
    static let moundRadius: Float = SpoonBallMound.radius
    /// Seconds a swing takes, and where in it the spoon is when the thumb lets go (just before level).
    static let swingSeconds = SpoonBallSwing.seconds
    static let swingAtTap = SpoonBallSwing.atTap
    /// The ring on a fielding chance's glove spot, once closed.
    static let gloveRingRadius: Float = F.gloveRingRadius
    /// The glove ring's size on a lay-out (its tighter timing).
    static let layoutRingScale: Float = 0.7
    /// Fading beads behind the ball in flight: how many (tier-scaled) and how far apart in time.
    static let trailStep = 0.03
    private(set) lazy var root = Entity()
    var players: [PlayerInfo] = []
    var subscription: EventSubscription?

    private lazy var camera = PerspectiveCamera()
    /// Where the camera is between shots, and whether it has been placed yet (the first frame cuts).
    private var rig = SpoonBallCamera()
    private var rigPlaced = false
    /// The view's size in points (`SpoonBallNarrowScreen` widens the camera on a squarer screen); zero until laid out.
    var viewSize: SIMD2<Float> = .zero
    private var isSetUp = false
    private var time: Double = 0

    /// A piece slot: the entity on the table, its "body" (tipped and lifted), the look it was built with (team,
    /// mark and person, so it is only rebuilt when one of them changes), its height (for the pointer), its mark token (if it
    /// carries a player's mark) and the figure's rig and state (`SpoonBallFigureState`, posed every frame).
    private struct Piece {
        var entity: Entity
        var body: Entity
        var look: PieceLook
        var height: Float = F.figureHeight
        var token: Entity?
        /// Whether it stands in a team ring (`SpoonBallLook.teamRing`): the fielders but the pitcher and the
        /// catcher, and the runners.
        var ringed = false
        /// The hand its oven mitt is on (nil: none, the batter and the runners).
        var glove: SpoonBallFigure.Side?
        var figure: SpoonBallFigureState?
    }
    typealias Fig = SpoonBallFigure
    private var fielders: [Piece] = []
    /// Whether the catcher is crouched behind the plate (posed with the big mitt) rather than out fielding.
    private var catcherHome = true
    private var runners: [Piece] = []
    /// Which runner (`DrawnRunner.id`) each of `runners` is drawing (nil: free), so a runner keeps its figure, its
    /// stride and its facing, however the list of runners reorders.
    private var runnerIDs: [Int?] = []
    /// Base running: a butter ring on each base a runner is heading for (`RunnerSpot.target`), so the player
    /// running them sees where everyone is going.
    private var runTargets: [Entity] = []
    private var batter = Piece(entity: Entity(), body: Entity(), look: PieceLook(team: -1))
    /// Who each runner figure is (`runners`' looks): the batter's person for the batter running from the plate,
    /// otherwise a teammate not already on the field. Nil: not yet given one (the team's next free teammate).
    private var runnerLooks: [AvatarLook?] = []
    /// Who is at bat (`batterPerson`), held through a play so the batter's figure never changes mid-swing.
    private var batterLook: AvatarLook?
    /// Each team's nine people (`lineup(team:view:)`), kept while the team's players and their looks stay the same.
    private var lineups: [Int: (ids: [PlayerID], players: [PlayerInfo], looks: [AvatarLook])] = [:]
    /// The background build of the people's figures (`peopleRequests`), when one is running.
    private var prewarming: Task<Void, Never>?
    /// The fielders' people as last worked out (`fieldingPeople`), and what from.
    private var fielding: (team: [AvatarLook], pitcher: PlayerID?, people: [AvatarLook?])?

    /// The spoon, pivoting at the batter's hands: one rigid piece (`SpoonBallLook.spoon`), only ever moved and
    /// turned. `poseAim` is the ring the batter lines up with: eased toward my own drag so the hands glide, and
    /// snapped to the ring once a swing is under way (`SpoonBallSwing.easedAim`).
    private lazy var spoonPivot = Entity()
    private var poseAim: Vec2?
    /// The load the waiting batter was last posed with (`SpoonBallSwing.easedLoad`): nil once the spoon is put
    /// away or swinging, so the next wait starts from its own load.
    private var poseLoad: Float?
    /// The catcher's oven mitt.
    private lazy var mitt = Entity()
    /// The ring I left on a pitch I took, frozen for the call.
    private var takenAim: (pitch: Int, aim: Vec2)?
    private lazy var ball = Entity()
    private lazy var tomato = Entity()
    /// A camera-facing ring around the tomato (chalk with a dark edge), so it reads on cloth, wood and stone.
    private lazy var halo = Entity()
    private var trail: [ModelEntity] = []
    private lazy var shadow = Entity()
    /// The pitch's own shadow: firmer than a contact shadow and the same size all the way in, so the batter can
    /// watch it run along the board to the plate.
    private lazy var pitchShadow = Entity()

    private lazy var zoneFrame = Entity()
    /// The pitcher's target on the zone: a butter sight (an open ring with four ticks pointing in, on a dark
    /// edge) whose open middle is where the dotted preview's last dot, the ball crossing the plate, sits.
    private lazy var aimDot = Entity()
    /// The pitcher's dotted preview of the pitch being aimed (`SpoonBallPitchPreview`).
    private var previewDots: [ModelEntity] = []
    /// Where the pitch's middle crossed: a soft tomato print of the ball with a chalk pip at its middle.
    private lazy var crossMark = Entity()
    /// The batter's spoon on the zone (`SpoonBallSpoonMark`): the bowl (unit radius, scaled each frame to the
    /// rules' reach oval) with its sweet spot filled inside it and a short neck toward the batter, and the
    /// flashes that light the part of it a swing met the ball with.
    private lazy var spoonRing = Entity()
    private lazy var spoonRingOval = Entity()
    /// The sweet spot (unit radius, scaled to the level's `SpoonBallFraming.perfectOvalRadius`), and the bowl,
    /// its end and the sweet spot lit up on contact.
    private lazy var sweetSpot = Entity()
    private lazy var bowlFlash = Entity()
    private lazy var endFlash = Entity()
    private lazy var sweetFlash = Entity()
    /// The bowl's opacity as last set (dimmed after a miss).
    private var spoonFade: Float = 1
    /// The batter's read: a ring on the zone plane at the ball's current spot that closes to the ball's size as
    /// it crosses (unit radius, scaled every frame; chalk, or butter at the moment to let go), with a pip on the
    /// ball's middle: the pip is what has to be in the bowl.
    private lazy var closingRing = Entity()
    private lazy var closingChalk = Entity()
    private lazy var closingButter = Entity()
    private lazy var closingPip = Entity()
    /// After a miss, a foul or a take with the ball's middle outside the bowl: a chalk line from the bowl's edge
    /// to where the ball's middle crossed (one unit long, scaled and turned each time).
    private lazy var missLine = Entity()
    /// The cutter's hairline: chalk, swapped for butter at the moment to let go.
    private lazy var hairlineChalk = Entity()
    private lazy var hairlineButter = Entity()
    /// The "now" mark: a butter pane over the zone that warms up as the pitch arrives and is full on in the
    /// Perfect band (`SpoonBallFraming.zoneGlow`).
    private lazy var zoneGlow = Entity()
    /// The timing rings on a fielding chance's glove spot: the closed ring and the one closing on it.
    private lazy var gloveRing = Entity()
    private lazy var gloveApproach = Entity()
    /// Running to the ball (a chance someone steers, `FieldChance.by`): where a fly ball will come down, as a
    /// shadow on the table at the glove spot, and a grounder's lane, a dotted chalk line from the plate to it.
    private lazy var landingShadow = Entity()
    private var laneDots: [Entity] = []
    /// A ring of light that spreads on the table from the glove on a catch. (Contact lights the spoon itself,
    /// `bowlFlash`, with the feel's flash spot; the ring that spread from the point of contact over the spoon's
    /// ring was one more circle on the zone.)
    private lazy var shock = Entity()
    private lazy var burst = ModelEntity()
    /// The feel's effects (`SpoonBallEffects`), built in `setUp`.
    private var effects: SpoonBallEffects?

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
        root.addChild(Self.makeRoom())
        root.addChild(Self.makeField())
        root.addChild(makeWall())
        root.addChild(Self.makeProps())
        makeFigures()
        makeBall()
        makeZone()
        makeRings()
        let effects = SpoonBallEffects()
        root.addChild(effects.root)
        self.effects = effects
    }

    /// A copy of a one-sided plane turned to face the other way, at the same place.
    private static func backFace(of plane: ModelEntity) -> ModelEntity {
        let back = plane.clone(recursive: false)
        back.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0]) * plane.orientation
        return back
    }

    /// The counter: walnut boards (`SpoonBallLook.table`) from far behind the camera to the back wall, far wider
    /// than any shot sees, with a soft pool of window light across the infield and the sky dome behind it all.
    private static func makeTable() -> Entity {
        let counter = Entity()
        counter.name = "table"
        counter.addChild(KitchenProps.skyDome(radius: 2400))
        counter.addChild(SpoonBallLook.table(min: [-F.counterHalfWidth, F.backWallZ], max: [F.counterHalfWidth, F.counterNearZ], y: 0))
        // The pool lifts its plane 0.002 x its size (0.3 here) above its origin: put it just over the board, under
        // the flour lines and the timing rings, so it warms the infield without washing them out.
        let pool = KitchenAtmosphere.lightPool(width: 150, depth: 110)
        pool.position = [12, boardTop + 0.01 - 0.3, -34]
        counter.addChild(pool)
        KitchenProps.castsShadows(counter, false)
        return counter
    }

    /// The room: the kit's back wall only (tile over a wooden upstand), where the counter ends at
    /// `SpoonBallFraming.backWallZ`. No cabinets, window or wall props: today the highest ray of any shot meets
    /// the wall 12 units up, so only the upstand and the first courses of tile are ever seen. At the toy scale the
    /// low batting shot looks level out, so the top of its picture meets the wall about 66 up: more tile, still
    /// well under the wall's top (165), so nothing past the wall is ever seen. Its haze sheet softens the far
    /// edge (off on the low tier by itself).
    private static func makeRoom() -> Entity {
        // The play area's half-extent (86, 62) centred 62 out, plus a 46 gap: the wall stands 170 out, 764 long.
        let centreZ: Float = -62
        let half = SIMD2<Float>(86, 62)
        let room = KitchenRoom.build(around: half, unit: 1.0, enclosure: .back, counter: .none,
                                     wallGap: -F.backWallZ + centreZ - half.y, cabinetTint: nil, window: false,
                                     props: false, haze: true)
        room.position = [0, 0, centreZ]
        return room
    }

    /// The field: the gingham cloth with its woven foul tapes, the bread-board infield with its juice groove and
    /// flour lines (baselines, the foul lines carried on to the board's edge, the batter's box), small plates for bases,
    /// a plate for home, the cookie mound and the two utensil crocks that stand for foul poles.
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

        // The outfield: one square of blue gingham turned to a diamond, its near edges parallel to the foul lines.
        add(SpoonBallLook.cloth(side: F.clothSide, top: placematTop), at: [0, 0, F.clothCentreZ], yaw: .pi / 4)
        // Its ironing creases and a slow mottle of light and shade, one see-through sheet a hair over the cloth
        // and under the tapes, so the outfield reads as a real cloth rather than a flat printed floor.
        add(KitchenAtmosphere.clothFolds(side: F.clothSide, panels: 4),
            at: [0, placematTop + Self.groundShadeLift, F.clothCentreZ], yaw: .pi / 4)

        // Foul lines: woven tapes on the cloth from the board's edge to the wall (a hem-blue band with a chalk
        // stripe, so they read on the check where a bare chalk line would not).
        let chalk = KitchenMaterial.chalk()
        // Flour on the board is dusted, not painted: a little of the grain shows through it.
        let flour = KitchenMaterial.chalk(opacity: Self.flourOpacity)
        let hem = KitchenMaterial.matteFood(SpoonBallLook.Tint.hem)
        let boardEdge = Float(Baseball.baseDistance) / 2 + F.boardSide / 2   // along a foul line from home: 39.5
        let fence = Float(Baseball.fenceDistance)
        for side in [-1, 1] as [Float] {
            let angle = side * .pi / 4
            let mid = (boardEdge + fence) / 2, length = fence - boardEdge
            add(.generateBox(width: 1.4, height: Layer.thickness, depth: length), hem,
                at: [sin(angle) * mid, placematTop + Layer.hem, -cos(angle) * mid], yaw: -angle)
            add(.generateBox(width: 0.8, height: Layer.thickness, depth: length), chalk,
                at: [sin(angle) * mid, placematTop + Layer.stripe, -cos(angle) * mid], yaw: -angle)
            // The same line in flour across the board, from the base to the board's edge.
            let run = (Float(Baseball.baseDistance) + boardEdge) / 2
            add(.generateBox(width: 0.45, height: Layer.thickness, depth: boardEdge - Float(Baseball.baseDistance)), flour,
                at: [sin(angle) * run, boardTop + Layer.flour, -cos(angle) * run], yaw: -angle)
        }

        // The bread-board infield, turned to a diamond, grain running toward centre field.
        let boardCentre = SIMD3<Float>(0, 0, F.boardCentreZ)
        add(.generateBox(width: F.boardSide, height: boardTop, depth: F.boardSide, cornerRadius: 0.3),
            SpoonBallLook.boardMaterial, at: boardCentre + [0, boardTop / 2, 0], yaw: .pi / 4)
        // Its juice groove: the detail that makes a wooden square a bread board.
        let groove = Entity()
        let grooveMaterial = KitchenMaterial.matteFood(SpoonBallLook.Tint.groove)
        let g = F.grooveSide / 2
        for (w, d, x, z) in [(F.grooveSide + 0.5, Float(0.5), Float(0), -g), (F.grooveSide + 0.5, 0.5, 0, g),
                             (0.5, F.grooveSide - 0.5, -g, 0), (0.5, F.grooveSide - 0.5, g, 0)] as [(Float, Float, Float, Float)] {
            let bar = KitchenProps.model(.generateBox(width: w, height: Layer.thickness, depth: d), grooveMaterial, name: "groove")
            bar.position = [x, Layer.groove, z]
            groove.addChild(bar)
        }
        add(groove, at: boardCentre + [0, boardTop, 0], yaw: .pi / 4)
        // Where the board meets the cloth: a soft shade along each edge, so the board sits on the cloth.
        let boardShade = Entity()
        for k in 0..<4 {
            let edge = KitchenAtmosphere.edgeShade(length: F.boardSide + 1, width: Self.boardShadeWidth)
            let a = Float(k) * .pi / 2
            edge.position = [sin(a) * F.boardSide / 2, 0, cos(a) * F.boardSide / 2]
            edge.orientation = simd_quatf(angle: a, axis: [0, 1, 0])
            boardShade.addChild(edge)
        }
        add(boardShade, at: [boardCentre.x, placematTop + Self.groundShadeLift, boardCentre.z], yaw: .pi / 4)
        // Flour baselines on the board: home, first, second, third, home.
        for base in 0..<4 {
            let a = F.world(Baseball.basePosition(base), height: 0), b = F.world(Baseball.basePosition((base + 1) % 4), height: 0)
            let mid = (a + b) / 2, d = b - a
            add(.generateBox(width: 0.45, height: Layer.thickness, depth: simd_length(d)), flour,
                at: [mid.x, boardTop + Layer.flour, mid.z], yaw: atan2(d.x, d.z))
        }
        // The batter's box: a flour outline round where the batter stands.
        let box = F.batterSpot, half = F.boxHalf
        for (w, d, dx, dz) in [(2 * half.x + 0.3, Float(0.3), Float(0), -half.y), (2 * half.x + 0.3, 0.3, 0, half.y),
                               (0.3, 2 * half.y, -half.x, 0), (0.3, 2 * half.y, half.x, 0)] as [(Float, Float, Float, Float)] {
            add(.generateBox(width: w, height: Layer.thickness, depth: d), flour, at: [box.x + dx, boardTop + Layer.flour, box.z + dz])
        }

        // Small dinner plates for bases and a big one for home, as wide as the zone that stands on it.
        for base in 1...3 {
            add(SpoonBallLook.basePlate(), at: F.world(Baseball.basePosition(base), height: boardTop))
        }
        add(KitchenProps.plate(unit: F.plateRadius / 13, tint: KitchenPalette.ceramic), at: [0, boardTop, 0])

        // The cookie mound.
        add(makeMound(), at: F.world(Baseball.fielderHomes[0], height: boardTop), yaw: 0.4)

        // Foul poles: a cream utensil crock at each foul corner, its wooden spoons standing over the wall.
        for degrees in [-45.0, 45.0] {
            add(KitchenProps.utensilCrock(unit: 0.45, tint: KitchenPalette.ceramic),
                at: F.world(Baseball.polar(F.poleDistance, degrees), height: placematTop), yaw: Float(degrees) * 0.03)
            // The crock is 7 x 0.45 = 3.2 round at its foot; a soft shade a little wider grounds it.
            add(KitchenProps.contactShadow(radius: 4.6),
                at: F.world(Baseball.polar(F.poleDistance, degrees), height: placematTop + Self.groundShadeLift))
        }
        KitchenProps.castsShadows(field, false)
        return field
    }

    /// The cookie mound, from `SpoonBallMound`'s sizes (today exactly the kit's cookie at unit 1.2; at the toy
    /// scale smaller, flatter and with small chips): a cookie-coloured disc on the board and its chocolate chips,
    /// in the board's frame (origin on the board's top under the cookie's middle).
    private static func makeMound() -> Entity {
        let mound = Entity()
        mound.name = "mound"
        let r = SpoonBallMound.radius, thick = SpoonBallMound.thickness
        let cookie = KitchenProps.model(.generateCylinder(height: thick, radius: r),
                                        SpoonBallLook.cookieMaterial, name: "cookie")
        cookie.position = [0, thick / 2, 0]
        mound.addChild(cookie)
        let chocolate = KitchenMaterial.matteFood(KitchenPalette.chocolate)
        for chip in SpoonBallMound.chips {
            let s = chip.size
            let e = KitchenProps.model(.generateBox(width: s.x, height: s.y, depth: s.z,
                                                    cornerRadius: SpoonBallMound.chipCorner * s.y),
                                       chocolate, name: "chip")
            e.position = [chip.spot.x, SpoonBallMound.chipCentre(chip), chip.spot.y]
            mound.addChild(e)
        }
        return mound
    }

    /// The outfield wall: a bar of milk chocolate on edge. Sixteen identical panels from foul line to foul line,
    /// their inner faces on the rules' fence circle, each turned to face home: one mesh, one material. Low and
    /// dark, so the tomato, both teams and the tile above it all separate from it, and a home run visibly clears
    /// it onto more cloth. Built once and never moved: it is the rules' fence (`Baseball.fenceDistance`), so a
    /// ball over it or off it leaves it standing exactly where the ruling put it. No physics anywhere in the scene.
    private func makeWall() -> Entity {
        let wall = Entity()
        wall.name = "wall"
        for index in 0..<F.wallPanels {
            let degrees = F.wallBearing(panel: index)
            let panel = SpoonBallLook.chocolatePanel(width: F.wallPanelWidth, height: F.wallHeight, depth: F.wallDepth)
            panel.position = F.world(Baseball.polar(Double(F.wallRadius), degrees), height: Self.wallPanelY)
            panel.orientation = simd_quatf(angle: -Float(degrees * .pi / 180), axis: [0, 1, 0])
            wall.addChild(panel)
            // The shade at the wall's foot on both sides, so the bar stands on the cloth instead of floating.
            let shade = KitchenAtmosphere.edgeShade(length: F.wallPanelWidth * 1.02, width: F.wallDepth + 2 * Self.wallShadeReach)
            shade.position = F.world(Baseball.polar(Double(F.wallRadius), degrees),
                                     height: Self.placematTop + Self.groundShadeLift)
            shade.orientation = panel.orientation
            wall.addChild(shade)
        }
        wall.addChild(SpoonBallLook.wallCrumbs())
        return wall
    }

    /// A wall panel's middle, standing on the cloth.
    static let wallPanelY: Float = placematTop + F.wallHeight / 2
    /// How far over the cloth or table the grounding shades lie: under the tapes (`SpoonBallLayers.hem` 0.03,
    /// whose boxes start 0.01 up) and well clear of the surface below at the camera's depth range.
    static let groundShadeLift: Float = 0.012
    /// The shade along the board's edges on the cloth: 2.4 across, so it reaches 1.2 out from the board.
    static let boardShadeWidth: Float = 2.4
    /// How far the shade at the chocolate wall's foot reaches out from each face.
    static let wallShadeReach: Float = 2.6
    /// The flour lines on the board (the tapes' chalk stripes on the cloth stay at the kit's 0.92).
    static let flourOpacity: Float = 0.8

    /// The kitchen round the toy, in the order the graphics tier keeps them: a bowl of lemons on a folded tea
    /// towel and a kettle at the edges of the field shot beside the cloth (cut by its left and right edges), then
    /// beyond the wall, on the cloth where home runs land, a loaf of bread and a folded tea towel
    /// (both lower than the wall, so the batting shot never sees a sliver of them over its top). None of them is
    /// in the batting or pitching frame.
    private static func makeProps() -> Entity {
        let props = Entity()
        props.name = "props"
        let u = figureUnit
        let profile = GraphicsSettings.profile
        var placed = 0
        func add(_ build: () -> Entity, _ x: Float, _ z: Float, y: Float = 0, yaw: Float = 0) {
            defer { placed += 1 }
            guard profile.includesProp(at: placed) else { return }
            let e = build()
            e.position = [x, y, z]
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
        }, -98, -50)
        add({ KitchenProps.kettle(unit: u, tint: KitchenPalette.glazes[1]) }, 100, -72, yaw: 2.4)
        add({ KitchenProps.breadLoaf(unit: 0.45) }, -16, -124, y: placematTop, yaw: 0.5)
        add({ SpoonBallLook.teaTowel(width: 22, depth: 16, stripe: KitchenPalette.glazes[1]) }, 18, -128, y: placematTop,
            yaw: -0.4)
        KitchenProps.castsShadows(props, false)
        return props
    }

    /// What a piece was built as (compared every frame, so a plain value: nothing allocated).
    private struct PieceLook: Equatable {
        var team: Int
        var mark: Int?
        var person: AvatarLook?
    }

    private static func look(team: Int, mark: Int?, person: AvatarLook?) -> PieceLook {
        PieceLook(team: team, mark: mark, person: person)
    }

    /// `team`'s figure (`SpoonBallLook.figure`, as `person` when given, its oven mitt on `glove`'s hand, or none)
    /// with a soft contact shadow, and, for a player's figure, their mark on a chalk token on the table in front of
    /// it; `ringed`, in its team ring. Faces +X.
    private static func piece(team: Int, mark: Int?, person: AvatarLook? = nil, ringed: Bool = false,
                              glove: Fig.Side? = nil) -> Piece {
        let kind = SpoonBallPieces.kind(team: team)
        let foot = SpoonBallPieces.footRadius(kind)
        let e = SpoonBallLook.figure(team: team, glove: glove ?? .left, look: person)
        e.addChild(KitchenProps.contactShadow(radius: SpoonBallPieces.contactShadowScale * foot))
        if ringed { e.addChild(SpoonBallLook.teamRing(team: team)) }
        var token: Entity?
        if let mark {
            let t = SpoonBallLook.markToken(colorIndex: mark, distance: foot + SpoonBallProportions.person(1.3),
                                            radius: SpoonBallProportions.person(1.0))
            t.name = "markToken"
            e.addChild(t)
            token = t
        }
        let body = e.findEntity(named: "body") ?? e
        let figure = SpoonBallFigureState(e)
        if glove == nil { figure.rig.showMitt(false) }
        return Piece(entity: e, body: body, look: look(team: team, mark: mark, person: person),
                     height: SpoonBallPieces.height(kind),
                     token: token, ringed: ringed, glove: glove, figure: figure)
    }

    /// Rebuilds `piece` if its team, mark or person changed, keeping where it stands, how it moves and whether it
    /// shows.
    private func dress(_ piece: inout Piece, team: Int, mark: Int?, person: AvatarLook?) {
        guard piece.look != Self.look(team: team, mark: mark, person: person) else { return }
        var fresh = Self.piece(team: team, mark: mark, person: person, ringed: piece.ringed, glove: piece.glove)
        fresh.entity.transform = piece.entity.transform
        fresh.entity.isEnabled = piece.entity.isEnabled
        fresh.figure?.carry(from: piece.figure)
        piece.entity.removeFromParent()
        root.addChild(fresh.entity)
        piece = fresh
    }

    private func makeFigures() {
        for (i, home) in Baseball.fielderHomes.enumerated() {
            // The pitcher and the catcher wear the mitt on the right hand (the pitcher throws from the first-base
            // side, where the tomato is held; the big mitt rests on that side of the plate), the rest on the left.
            let f = Self.piece(team: 1, mark: nil, ringed: i >= 2, glove: i <= 1 ? Fig.pitcherGlove : .left)
            f.entity.position = Self.ground(home)
            if i == 1 { f.entity.scale = SIMD3(repeating: Fig.catcherScale / SpoonBallProportions.figure) }
            root.addChild(f.entity)
            fielders.append(f)
        }
        for _ in 0..<4 {
            let r = Self.piece(team: 0, mark: nil, ringed: true)
            r.entity.isEnabled = false
            root.addChild(r.entity)
            runners.append(r)
        }
        for _ in 0..<4 {
            let ring = Self.flatRing(radius: 2.6, width: 0.7, colour: KitchenPalette.butter, opacity: 0.9, lift: 0.06)
            ring.isEnabled = false
            root.addChild(ring)
            runTargets.append(ring)
        }
        batter = Self.piece(team: 0, mark: nil)
        batter.entity.position = F.batterSpot
        root.addChild(batter.entity)

        // The wooden spoon, held at the hands (posed every frame by `SpoonBallSwing.pose`; the level only shapes the
        // line through a ring at contact, so any does for the rest pose).
        let rest = SpoonBallSwing.pose(aim: .zero, kind: SpoonBallPieces.kind(team: 0), difficulty: .easy, load: 0,
                                       progress: nil)
        spoonPivot.position = rest.hands
        spoonPivot.addChild(SpoonBallLook.spoon())
        root.addChild(spoonPivot)

        // The catcher's oven mitt, resting beside the plate.
        mitt = SpoonBallLook.ovenMitt()
        mitt.position = F.mittRest
        mitt.scale = SIMD3(repeating: SpoonBallProportions.figure)
        root.addChild(mitt)
        // (No pointer over my own piece: the cone in my colour that hung over the pitcher, big and blue in the
        // pitcher's long-lens shot, said nothing the controls, the turn strip and the shot itself don't.)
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
        halo.facesCamera()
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

    /// The strike zone: a thin square frame standing across the plate on its rim, sized to the batter
    /// (`SpoonBallProportions`). Three layers: a faint dark edge behind (it outlines the frame on the pale cloth),
    /// a slim, shallow cream enamel band (a thin cutter's edge, not a glass box), and a chalk hairline on its front
    /// face (the guaranteed read; butter at the moment to let go). A very faint chalk pane fills it. The drawn band
    /// sits inside `cutterBand` from the zone's edge, so everything kept clear of `zoneOuter` is clear of it. Then
    /// the pitcher's target, the crossing mark, the batter's spoon ring, the closing ring and the miss line.
    private func makeZone() {
        let half = F.zoneScale, k = F.zoneUnit   // drawn in the zone's own terms
        let band = 0.15 * k            // the drawn band's face, inside `F.cutterBand`
        let mid = half + band / 2      // the band's centre line
        let deep = 0.12 * k            // how deep the band is behind its face
        /// Four bars `width` wide on the band's centre line, `depth` deep, at z.
        func bars(width: Float, depth: Float, z: Float, corner: Float = 0, _ material: any RealityKit.Material, into holder: Entity) {
            for (w, h, x, y) in [(2 * mid + width, width, 0, mid), (2 * mid + width, width, 0, -mid),
                                 (width, 2 * mid - width, mid, 0), (width, 2 * mid - width, -mid, 0)] as [(Float, Float, Float, Float)] {
                let e = ModelEntity(mesh: .generateBox(width: w, height: h, depth: depth, cornerRadius: corner), materials: [material])
                e.position = [x, y, z]
                holder.addChild(e)
            }
        }
        // The band's face at z = 0.1, just behind the zone plane's marks, its shallow depth behind; the faint dark
        // edge just behind that.
        bars(width: band + 0.08 * k, depth: 0.02, z: 0.1 - deep - 0.03,
             KitchenMaterial.unlit(KitchenPalette.rubber, opacity: 0.4), into: zoneFrame)
        bars(width: band, depth: deep, z: 0.1 - deep / 2, corner: 0.03 * k,
             KitchenMaterial.enamel(tint: KitchenPalette.ceramic), into: zoneFrame)
        bars(width: 0.08 * k, depth: 0.02, z: 0.11, KitchenMaterial.unlit(KitchenPalette.chalk), into: hairlineChalk)
        bars(width: 0.1 * k, depth: 0.02, z: 0.11, KitchenMaterial.unlit(KitchenPalette.butter), into: hairlineButter)
        hairlineButter.isEnabled = false
        zoneFrame.addChild(hairlineChalk)
        zoneFrame.addChild(hairlineButter)
        let pane = ModelEntity(mesh: .generatePlane(width: 2 * half, height: 2 * half),
                               materials: [KitchenMaterial.unlit(KitchenPalette.chalk, opacity: 0.04)])
        pane.position = [0, 0, -0.05]
        zoneFrame.addChild(pane)
        // A plane has one face: turn a copy round so the pane shows from behind the mound too (`moundSide`).
        zoneFrame.addChild(Self.backFace(of: pane))
        zoneFrame.position = [0, F.zoneY, 0]
        KitchenProps.castsShadows(zoneFrame, false)
        root.addChild(zoneFrame)

        // The "now" pane: a little butter over the zone, in front of the chalk pane.
        let glow = ModelEntity(mesh: .generatePlane(width: 2 * half, height: 2 * half),
                               materials: [KitchenMaterial.unlit(KitchenPalette.butter, opacity: 0.30)])
        glow.components.set(DynamicLightShadowComponent(castsShadow: false))
        zoneGlow.addChild(glow)
        zoneGlow.addChild(Self.backFace(of: glow))
        zoneGlow.position = [0, F.zoneY, -0.04]
        zoneGlow.isEnabled = false
        root.addChild(zoneGlow)

        // The closing ring (unit radius, scaled to `closingRingRadius` every frame): a chalk line on a dark edge,
        // with a butter line to swap in at the moment: thick and dark-edged so it reads on the cream (John's video).
        closingRing.addChild(Self.flatRing(radius: 1, width: 0.5, colour: KitchenPalette.rubber, opacity: 0.9,
                                           upright: true, lift: 0))
        closingChalk = Self.flatRing(radius: 1, width: 0.3, colour: KitchenPalette.chalk, opacity: 1, upright: true, lift: 0.01)
        closingButter = Self.flatRing(radius: 1, width: 0.3, colour: KitchenPalette.butter, opacity: 1, upright: true, lift: 0.01)
        closingButter.isEnabled = false
        closingRing.addChild(closingChalk)
        closingRing.addChild(closingButter)
        closingRing.isEnabled = false
        root.addChild(closingRing)
        // The pip on the ball's middle, drawn with the closing ring: the part of the ball that has to be in the
        // bowl (`SpoonBallSpoonMark`). A chalk dot on a dark edge, at its true size (it is not scaled).
        let pip = SpoonBallSpoonMark.ballPipRadius()
        closingPip.addChild(Self.disc(radius: pip * 1.45, colour: KitchenPalette.rubber, opacity: 0.8, lift: 0))
        closingPip.addChild(Self.disc(radius: pip, colour: KitchenPalette.chalk, opacity: 1, lift: 0.01))
        closingPip.isEnabled = false
        root.addChild(closingPip)

        // The miss line: one chalk box a unit long along x, scaled and turned to join the bowl's edge to the mark.
        let line = ModelEntity(mesh: .generateBox(width: 1, height: 0.12, depth: 0.02),
                               materials: [KitchenMaterial.unlit(KitchenPalette.chalk)])
        line.position = [0.5, 0, 0]
        line.components.set(DynamicLightShadowComponent(castsShadow: false))
        missLine.addChild(line)
        missLine.isEnabled = false
        root.addChild(missLine)

        // The pitcher's target: a sight, not a disc. An open butter ring (radius `aimMarkDrawn`, 0.6) on a dark
        // edge, with four short ticks pointing in to its open middle, where the dotted preview's last dot (the
        // ball crossing the plate) sits; so the preview runs into the sight instead of a red dot lying on a
        // butter one.
        aimDot.addChild(Self.flatRing(radius: 0.6, width: 0.26, colour: KitchenPalette.rubber, opacity: 0.8,
                                      upright: true, lift: 0))
        aimDot.addChild(Self.flatRing(radius: 0.6, width: 0.13, colour: KitchenPalette.butter, opacity: 1,
                                      upright: true, lift: 0.01))
        for k in 0..<4 {
            let angle = Float(k) * .pi / 2
            let tick = Entity()
            for (w, h, colour, opacity, lift) in [(Float(0.34), Float(0.17), KitchenPalette.rubber, Float(0.8), Float(0.005)),
                                                  (Float(0.28), Float(0.09), KitchenPalette.butter, Float(1), Float(0.015))] {
                let bar = ModelEntity(mesh: .generateBox(width: w, height: h, depth: 0.01),
                                      materials: [KitchenMaterial.unlit(colour, opacity: opacity)])
                bar.position = [0.6 - 0.14, 0, lift]   // from the ring in toward the middle
                bar.components.set(DynamicLightShadowComponent(castsShadow: false))
                tick.addChild(bar)
            }
            tick.orientation = simd_quatf(angle: angle, axis: [0, 0, 1])
            aimDot.addChild(tick)
        }
        aimDot.isEnabled = false
        root.addChild(aimDot)

        // The pitcher's preview: a row of tomato-red dots (unit radius, scaled each frame) along the aimed pitch.
        let previewMesh = MeshResource.generateSphere(radius: 1)
        for k in 0..<SpoonBallPitchPreview.dots {
            let e = ModelEntity(mesh: previewMesh, materials: [KitchenMaterial.unlit(KitchenPalette.tomato)])
            e.components.set(OpacityComponent(opacity: SpoonBallPitchPreview.dotOpacity(k)))
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            e.isEnabled = false
            root.addChild(e)
            previewDots.append(e)
        }

        // Where the pitch's middle crossed (built at the ball's radius, scaled to the ball's size in the shot): a
        // soft tomato print of the ball, a thin rim, and the chalk pip on its middle, the same pip the closing ring
        // carried, so "was the pip in the bowl?" is the whole read. Filled, not a ring, so it never reads as a
        // second ring crossing the spoon's.
        crossMark.addChild(Self.disc(radius: F.ballRadius, colour: KitchenPalette.tomato, opacity: 0.45, lift: 0.04))
        crossMark.addChild(Self.flatRing(radius: F.ballRadius, width: 0.08 * F.zoneUnit, colour: KitchenPalette.tomato,
                                         opacity: 0.9, upright: true, lift: 0.045))
        let middle = F.ballRadius * SpoonBallSpoonMark.ballPipShare
        crossMark.addChild(Self.disc(radius: middle * 1.45, colour: KitchenPalette.rubber, opacity: 0.8, lift: 0.05))
        crossMark.addChild(Self.disc(radius: middle, colour: KitchenPalette.chalk, opacity: 1, lift: 0.055))
        crossMark.isEnabled = false
        root.addChild(crossMark)

        // The spoon (`SpoonBallSpoonMark`), built at unit radius and scaled to the rules' reach oval: the bowl's
        // soft butter face, its butter rim on a dark edge (it reads on the chalk pane and on the board behind; the
        // rim is drawn in unit radius, about 2 pt on the phone), the sweet spot filled deeper, and a short neck out
        // of its left side toward the batter's hands, thinner and fainter than the bowl: exactly the rules' neck
        // (`Baseball.neckHit`), where a ball is ticked foul off the handle.
        let neck = SpoonBallSpoonMark.neckLength, neckHalf = SpoonBallSpoonMark.neckHalf
        for (colour, opacity, grow, lift) in [(KitchenPalette.rubber, Float(0.5), Float(0.07), Float(-0.004)),
                                              (KitchenPalette.butter, Float(0.6), Float(0), Float(-0.002))] {
            let bar = ModelEntity(mesh: .generateBox(width: neck + 0.1, height: 2 * (neckHalf + grow), depth: 0.01,
                                                     cornerRadius: 0.004),
                                  materials: [KitchenMaterial.unlit(colour, opacity: opacity)])
            bar.position = [-1 - neck / 2 + 0.05, 0, lift]
            bar.components.set(DynamicLightShadowComponent(castsShadow: false))
            spoonRingOval.addChild(bar)
        }
        spoonRingOval.addChild(Self.disc(radius: 1, colour: KitchenPalette.butter, opacity: 0.2, lift: 0))
        spoonRingOval.addChild(Self.flatRing(radius: 1, width: 0.24, colour: KitchenPalette.rubber, opacity: 0.75,
                                             upright: true, lift: 0.004))
        spoonRingOval.addChild(Self.flatRing(radius: 1, width: 0.14, colour: KitchenPalette.butter, opacity: 1,
                                             upright: true, lift: 0.008))
        // The sweet spot (`Tuning.perfectSpot` of the bowl), unit radius, scaled to the match's level each frame.
        sweetSpot.addChild(Self.disc(radius: 1, colour: KitchenPalette.butter, opacity: 0.42, lift: 0.006))
        spoonRingOval.addChild(sweetSpot)
        // The flashes on contact (opacity set each frame): the whole bowl chalk, its end (the tip's or the
        // handle's, moved to that side), the sweet spot butter.
        bowlFlash.addChild(Self.disc(radius: 1, colour: KitchenPalette.chalk, opacity: 0.6, lift: 0.01))
        endFlash.addChild(Self.disc(radius: 0.34, colour: KitchenPalette.chalk, opacity: 0.95, lift: 0.012))
        sweetFlash.addChild(Self.disc(radius: 1, colour: KitchenPalette.butter, opacity: 1, lift: 0.011))
        for flash in [bowlFlash, endFlash, sweetFlash] {
            flash.isEnabled = false
            spoonRingOval.addChild(flash)
        }
        spoonRing.addChild(spoonRingOval)
        spoonRing.isEnabled = false
        root.addChild(spoonRing)
    }

    /// A flat disc of `radius` facing the plate camera (its face toward +z), `lift` in front of its holder.
    private static func disc(radius: Float, colour: HexColor, opacity: Float, lift: Float) -> Entity {
        let holder = Entity()
        let e = ModelEntity(mesh: .generateCylinder(height: 0.004, radius: radius),
                            materials: [KitchenMaterial.unlit(colour, opacity: opacity)])
        e.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])   // face the camera
        e.position = [0, 0, lift]
        e.components.set(DynamicLightShadowComponent(castsShadow: false))
        holder.addChild(e)
        return holder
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
        landingShadow = KitchenProps.contactShadow(radius: Self.landingShadowRadius, opacity: 0.6)
        landingShadow.isEnabled = false
        root.addChild(landingShadow)
        for _ in 0..<Self.laneDotCount {
            let dot = ModelEntity(mesh: .generateCylinder(height: 0.02, radius: 0.22),
                                  materials: [KitchenMaterial.unlit(KitchenPalette.chalk)])
            dot.components.set(DynamicLightShadowComponent(castsShadow: false))
            dot.isEnabled = false
            root.addChild(dot)
            laneDots.append(dot)
        }
        shock.addChild(Self.flatRing(radius: 1, width: 0.16, colour: KitchenPalette.butter, opacity: 1, lift: 0.06))
        shock.isEnabled = false
        root.addChild(shock)
    }

    // MARK: Per frame

    func update(client: BaseballClient, feel: SpoonBallFeelWatch, now: Double, delta: Double) {
        guard let view = client.view else { return }
        let still = UIAccessibility.isReduceMotionEnabled
        time += delta
        // The aim stick moves the spoon ring on every frame, so it glides (the view's loop steps it too).
        client.stepAimStick(at: now)
        updateCamera(client: client, now: now, delta: delta)
        let battingSide = view.battingTeam, fieldingSide = view.pitchingTeam
        let pitcherMark = colorIndex(of: view.pitcher), batterMark = colorIndex(of: view.batter)
        let fielding = fieldingPeople(view: view)
        for i in fielders.indices {
            dress(&fielders[i], team: fieldingSide, mark: i == 0 ? pitcherMark : nil, person: fielding[i])
        }
        if runnerLooks.count != runners.count { runnerLooks = Array(repeating: nil, count: runners.count) }
        if view.phase != .play || batterLook == nil { batterLook = batterPerson(view: view) }
        for i in runners.indices {
            dress(&runners[i], team: battingSide, mark: nil,
                  person: runnerLooks[i] ?? spareTeammate(view: view, slot: i))
        }
        dress(&batter, team: battingSide, mark: batterMark, person: batterLook)

        let hit = view.phase == .play ? view.hit : nil
        let chance = view.phase == .play && hit == nil ? view.chance : nil
        let playTime = client.playTime(at: now)
        // The settled play after a fielding chance carries on from the glove (see `BaseballClient.motionTime`).
        let motionTime = client.motionTime(at: now)
        let pitchTime = client.pitchTime(at: now)

        let mode = ballMode(client: client, view: view, hit: hit, chance: chance, now: now, playTime: playTime,
                            motionTime: motionTime, pitchTime: pitchTime)
        let ballPosition = updateBall(mode, view: view, client: client, now: now, playTime: playTime, delta: delta)
        // On a throw that arrived late here, the runners and the covering fielders hold where they had got to.
        let held = client.heldUntil
        // A foul pop-up nobody caught: its fielder stays where they ran for it (`PublicView.foul`).
        let ran = chance ?? (view.phase == .play && hit == nil ? view.foul : nil)
        updateFielders(client: client, view: view, hit: hit, chance: ran, now: now, playTime: motionTime, held: held,
                       pitchTime: pitchTime, ball: ballPosition, delta: delta, feel: feel, still: still)
        updateMitt(view: view, hit: hit, chance: chance, playTime: playTime, pitchTime: pitchTime,
                   playStart: client.playStartOnPitchClock)
        // Asked once a frame (it steps the runners' following); the feel's watch reads the same list.
        let drawn = client.followedRunners(at: now, still: still)
        updateRunners(drawn, view: view, delta: delta, feel: feel, now: now, still: still)
        updateBatter(client: client, view: view, now: now, playTime: playTime, pitchTime: pitchTime, delta: delta)
        updateZone(client: client, view: view, hit: hit, chance: chance, now: now, playTime: playTime,
                   pitchTime: pitchTime)
        updateRings(client: client, view: view, hit: hit, chance: chance, now: now, playTime: playTime,
                    motionTime: motionTime, pitchTime: pitchTime)
        updateFeel(client: client, feel: feel, view: view, hit: hit, drawn: drawn, ball: ballPosition, now: now,
                   motionTime: motionTime, pitchTime: pitchTime, still: still)
    }

    // MARK: Feel

    /// The feel (`SpoonBallFeel`, docs/ART_DIRECTION.md "Feel"): steps the watch with this frame's runners and
    /// draws its bursts, the glint on a pitch nearing the zone (until my own swing) and a fly ball's landing marker.
    private func updateFeel(client: BaseballClient, feel: SpoonBallFeelWatch, view: Baseball.PublicView,
                            hit: Baseball.HitRecord?, drawn: [DrawnRunner], ball: SIMD3<Float>?, now: Double,
                            motionTime: Double, pitchTime: Double, still: Bool) {
        feel.update(client: client, runners: drawn, at: now, ballScale: plateScale)
        guard let effects else { return }
        effects.update(bursts: feel.bursts, still: still, eye: rig.eye)
        var glint: Float = 0
        if view.phase == .pitch, client.mySwing == nil, let pitch = view.pitch,
           Baseball.pitchPoint(pitch, at: pitchTime).released {
            glint = SpoonBallFeel.pitchGlint(closure: Baseball.ringClosure(pitch, at: pitchTime))
        }
        effects.updateGlint(glint, ball: ball, radius: F.ballRadius * self.ball.scale.x, time: time, still: still)
        var marker: (spot: SIMD3<Float>, size: Float, opacity: Float)?
        if let hit, let m = SpoonBallFeel.landingMarker(hit: hit, at: motionTime) {
            let w = F.world(F.drawnSpot(m.spot), height: 0)
            marker = ([w.x, Self.groundHeight(x: w.x, z: w.z), w.z], m.size, m.opacity)
        }
        effects.updateLanding(marker, radius: Self.gloveRingRadius)
    }

    private func colorIndex(of id: PlayerID?) -> Int? {
        guard let id else { return nil }
        return players.first { $0.id == id }?.colorIndex
    }

    // MARK: Who is who

    /// `team`'s nine people: its players' own characters first (in the team's order), then teammates generated
    /// from the team's side and who is on it (`AvatarLook.lineup`), so every phone fills the field with the same
    /// people with nothing sent, and a team keeps its people from game to game with the same friends. Made again
    /// only when the team or the players change (checked by plain comparisons, nothing allocated a frame).
    private func lineup(team t: Int, view: Baseball.PublicView) -> [AvatarLook] {
        let ids = t < view.teams.count ? view.teams[t] : []
        if let known = lineups[t], known.ids == ids, known.players == players { return known.looks }
        let own = ids.compactMap { id in players.first { $0.id == id }?.displayLook }
        let seed = "spoonball-\(t)-" + ids.map(\.rawValue).sorted().joined(separator: ",")
        let looks = Array((own + AvatarLook.lineup(seed: seed, count: 9, avoiding: own)).prefix(9))
        lineups[t] = (ids, players, looks)
        // New people (a player joined or changed their look): build both teams' figures in the background, a
        // figure a frame, so the next change of sides only clones.
        prewarming?.cancel()
        let requests = peopleRequests(view: view)
        prewarming = Task { await ToyFigureLook.prewarm(requests) }
        return looks
    }

    /// Every person figure the match can show: each team's nine people in their own kit, with the mitt on either
    /// hand (the pitcher and catcher wear it on the right, everyone else on the left; the batter and runners
    /// carry the left-hand figure with the mitt hidden).
    func peopleRequests(view: Baseball.PublicView) -> [ToyFigureLook.Request] {
        var requests: [ToyFigureLook.Request] = []
        for t in 0...1 {
            for look in lineup(team: t, view: view) {
                for glove in [Fig.Side.left, Fig.pitcherGlove] {
                    requests.append(ToyFigureLook.Request(palette: SpoonBallOutfit.palette(team: t),
                                                          outfit: SpoonBallOutfit.outfit(team: t, glove: glove),
                                                          scale: SpoonBallProportions.figure, look: look))
                }
            }
        }
        return requests
    }

    /// The look of the player `id`, if they are in the match.
    private func person(_ id: PlayerID?) -> AvatarLook? {
        guard let id else { return nil }
        for player in players where player.id == id { return player.displayLook }
        return nil
    }

    /// The fielding side's people by fielder: the pitcher is the pitching player, the rest the team's other
    /// people in order. Kept until the side, the pitcher or the team's people change.
    private func fieldingPeople(view: Baseball.PublicView) -> [AvatarLook?] {
        let team = lineup(team: view.pitchingTeam, view: view)
        if let known = fielding, known.team == team, known.pitcher == view.pitcher { return known.people }
        var rest = team
        let pitcher = person(view.pitcher) ?? rest.first
        if let pitcher, let at = rest.firstIndex(of: pitcher) { rest.remove(at: at) }
        let people = (0..<fielders.count).map { i in i == 0 ? pitcher : (i - 1 < rest.count ? rest[i - 1] : nil) }
        fielding = (team, view.pitcher, people)
        return people
    }

    /// Whether `look` is on a runner on the field (other than runner figure `except`).
    private func onBase(_ look: AvatarLook, except: Int? = nil) -> Bool {
        for k in runners.indices where k != except && k < runnerLooks.count && runners[k].entity.isEnabled {
            if runnerLooks[k] == look { return true }
        }
        return false
    }

    /// The batter: the batting player, unless their character is already out on a base (a team of one bats every
    /// time), when the next teammate not on the field steps in, so nobody is in two places.
    private func batterPerson(view: Baseball.PublicView) -> AvatarLook? {
        if let mine = person(view.batter), !onBase(mine) { return mine }
        let team = lineup(team: view.battingTeam, view: view)
        return team.dropFirst().first { !onBase($0) } ?? team.first
    }

    /// A teammate for runner figure `slot` before it has been given one: the batting side's people from the second
    /// on, the first that is not batting or on a base.
    private func spareTeammate(view: Baseball.PublicView, slot: Int) -> AvatarLook? {
        let team = lineup(team: view.battingTeam, view: view)
        var skip = slot
        for look in team.dropFirst() where look != batterLook && !onBase(look, except: slot) {
            if skip == 0 { return look }
            skip -= 1
        }
        return team.first
    }

    // MARK: Camera

    /// Moves the camera toward where this phone wants it (`SpoonBallFraming.aim`: the fixed shots, and once the
    /// ball is in play a camera that follows it and the fielder going for it). Under Reduce Motion: only the
    /// fixed shots, cut to.
    private func updateCamera(client: BaseballClient, now: Double, delta: Double) {
        let still = UIAccessibility.isReduceMotionEnabled
        let aim = F.aim(for: client, at: now, still: still)
        rig.follow(aim, dt: delta, cut: !rigPlaced || still)
        rigPlaced = true
        // Widened on a screen squarer than a phone's (an iPad); exactly `rig.fieldOfView` on a phone.
        let fieldOfView = SpoonBallNarrowScreen.fieldOfView(rig.fieldOfView, width: viewSize.x, height: viewSize.y)
        if abs(camera.camera.fieldOfViewInDegrees - fieldOfView) > 0.001 {
            camera.camera.fieldOfViewInDegrees = fieldOfView
        }
        // A soft nudge in (and a hair of roll) as the spoon meets the ball (`SpoonBallFeel.cameraNudge`): never a
        // shake, none under Reduce Motion. The shot the field overlays project through stays the rig's own.
        let contact = SpoonBallFeel.contact(client: client, at: now)
        let nudge = SpoonBallFeel.cameraNudge(age: contact?.age, quality: contact?.quality ?? 0,
                                              mine: client.myContact != nil, still: still)
        let eye = nudge.push > 0 ? rig.eye + (rig.look - rig.eye) * nudge.push : rig.eye
        camera.look(at: rig.look, from: eye, relativeTo: nil)
        if nudge.roll != 0 { camera.orientation = camera.orientation * simd_quatf(angle: nudge.roll, axis: [0, 0, 1]) }
        // The throw targets over the field project the bases through this frame's camera.
        client.cameraShot = rig.shot
    }

    // MARK: Figures

    /// Fielders at their spots or running a play out (legs and arms swinging with their speed), facing the ball
    /// (or the way they run, looking over at it); the mitt held ready while the ball is live, and the fielder
    /// nearest it reaching for it and stepping back so the ball sits in the mitt; a throw brings the other arm
    /// through (seen from the ball leaving the hands, `SpoonBallFigure.BallWatch`); a fielder laying out for a
    /// chance tips over whole about its feet, lifted a little, mitt stretched out; an old-style dive stretches out. The pitcher holds the
    /// tomato through the wind-up and comes through after it, rocking back and forward. The catcher, crouched
    /// behind the plate, is posed with its mitt (`updateMitt`). The chance's fielder runs the route as this phone
    /// draws it (`BaseballClient.fielderSpot`: steered, with any correction blended out).
    private func updateFielders(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                                chance: Baseball.FieldChance?, now: Double, playTime: Double, held: Double,
                                pitchTime: Double, ball: SIMD3<Float>?, delta: Double, feel: SpoonBallFeelWatch,
                                still: Bool) {
        let playing = view.phase == .play
        let dt = Float(delta)
        // The ball the fielders watch: in play, or (mitts ready, nobody reaching) on its way to the plate.
        let live = playing || view.phase == .pitch ? ball : nil
        // Only the fielder nearest a ball in play reaches for it.
        var nearest = -1
        if playing, let ball {
            var best = Float.greatestFiniteMagnitude
            for i in fielders.indices {
                let d = simd_distance(fielders[i].entity.position * [1, 0, 1], ball * [1, 0, 1])
                if d < best { (nearest, best) = (i, d) }
            }
        }
        catcherHome = true
        // A steal (`Baseball.StealThrow`): the fielder covering the bag runs over to it (and back if nothing is
        // thrown; on from where it was if the ball is hit), and the catcher pops up out of the crouch to throw.
        let stealing = view.phase == .pitch || view.phase == .play ? view.steal : nil
        let stealThrow = stealing.flatMap { steal in view.pitch.flatMap { Baseball.stealThrow(steal, pitch: $0) } }
        let catcherUp = stealThrow.map { Baseball.stealCatcherUp($0, at: pitchTime) } ?? false
        for i in fielders.indices {
            let piece = fielders[i]
            guard var figure = piece.figure else { continue }
            var p = playing ? client.fielderSpot(i, hit: hit, chance: chance, choice: hit == nil ? view.throwChoice : nil,
                                                 held: held, now: now) : Baseball.fielderHomes[i]
            if let steal = stealing, let pitch = view.pitch, hit == nil, chance == nil,
               let cover = Baseball.stealCoverSpot(i, steal: steal, pitch: pitch, at: pitchTime) {
                p = cover
            } else if hit != nil || chance != nil, let carry = client.stealCoverOffset(i, at: now) {
                p = p + carry
            }
            // Run to, never jumped to (`BaseballClient.followedFielder`; not the fielder I'm steering).
            p = client.followedFielder(i, to: p, at: now)
            // Making a throw (`Baseball.throwPose`): the transfer and wind-up up to the release, a step toward the
            // throw, then the follow-through; facing where it goes.
            let throwPose = playing ? Baseball.throwPose(i, hit: hit, covers: view.run?.covers,
                                                         at: client.motionTime(at: now)) : nil
            if let throwPose { p = p + throwPose.toward * (Baseball.throwStep(fielder: i) * throwPose.step) }
            // How far the catcher is from its spot behind the plate (used for the catcher only).
            let catcherAway = Float((p - Baseball.fielderHomes[1]).length)
            if i == 1, catcherAway < Fig.catcherHome, !catcherUp { continue }
            if i == 1 { catcherHome = false }
            // The pitcher stands a step to the first-base side of the cookie's middle, where it holds the tomato.
            var feet = Self.ground(i == 0 ? p + Vec2(Double(Fig.pitcherStep), 0) : p)
            if i == 1 { feet = Fig.catcherDrawn(feet, away: catcherAway) }
            let gait = figure.gait(feet: feet, delta: dt)
            // Puffs under hard-running feet (`SpoonBallFeelWatch.footfall`); fielders by negative ids.
            feel.footfall(id: -1 - i, stride: figure.stride, run: gait.run, feet: feet, at: now, still: still)
            var run = gait.run
            let heading = gait.heading
            // Face the ball while it's live, home plate otherwise (the pitcher straight in); running elsewhere,
            // the way it runs, the head turned to the ball.
            var watching = Fig.yaw(facing: (playing ? ball ?? .zero : .zero) - feet)
            if i == 0, !playing { watching = Fig.pitcherYaw }
            if let throwPose { watching = Fig.yaw(facing: F.world(throwPose.toward, height: 0)) }
            var yaw = figure.turn(toward: run > 0.5 && throwPose == nil ? heading ?? watching : watching, delta: dt)
            // Laid out for it (`BaseballClient.layoutPose`): turned at once the way it dived, not running, the whole
            // figure tipped over about its feet and lifted a little, mitt out (the slide along the ground is in
            // `p`); the ring, the contact shadow and the token stay flat on the table.
            let layout = client.layoutPose(i, hit: hit, chance: chance, now: now)
            if let layout {
                if layout.toward.length > 0.01 {
                    yaw = Float(layout.toward.angle)
                    figure.yaw = yaw
                }
                run = 0
            }
            let look = watching.map { Fig.look(from: yaw, toward: $0) } ?? 0
            // The fielder nearest the ball steps back to take it in the mitt, unless it is laid out or someone is
            // steering it (then it stands exactly where it is run to).
            let steered = (chance ?? hit?.chance).map { $0.fielder == i && $0.by != nil } ?? false
            if i == nearest, layout == nil, !steered, let ball {
                feet = Fig.steppedBack(feet: feet, ball: ball, yaw: yaw)
                feet.y = Self.groundHeight(x: feet.x, z: feet.z)
            }
            var tip: Float = 0
            var lift: Float = 0
            // The catcher out fielding grows to full size as it leaves the plate.
            let scale = i == 1 ? Fig.catcherScale(away: catcherAway) : SpoonBallProportions.figure
            if let layout {
                tip = Fig.layoutTip(down: Float(layout.down), toward: layout.toward, at: p, side: piece.glove ?? .left,
                                    scale: scale)
                lift = Fig.layoutLift * Float(min(max(layout.down, 0), 1))
            } else if let c = chance ?? hit?.chance, c.fielder == i, Baseball.drawsDive(c, route: client.drawnRoute) {
                // A dive: stretch out through the moment the ball arrives, lie there a beat, and get up before the
                // throw (`Baseball.diveDown`; sooner after a miss, to chase the ball).
                let pickup = hit.flatMap { $0.fielded == false && $0.fielder == i ? $0.fieldTime : nil }
                let up = Baseball.diveUpAt(c, pickup: pickup)
                tip = 1.15 * Float(Baseball.diveDown(c, upAt: up, at: playTime))
            }
            if i == 0, view.phase == .pitch { tip = Fig.pitcherRock(time: pitchTime) }
            let place = Fig.Placement(feet: feet, yaw: yaw, tip: tip, lift: lift, scale: scale)
            figure.place(place, entity: piece.entity, body: piece.body)
            if let layout {
                figure.pose(Fig.layingOut(ball: ball.map(place.local), down: Float(layout.down),
                                          side: piece.glove ?? .left))
            } else if i == 0, view.phase == .aim || view.phase == .pitch {
                figure.pose(Fig.pitching(ball: ball.map(place.local), time: view.phase == .pitch ? pitchTime : 0))
            } else {
                let hands = place.world(figure.glove)
                let watched = figure.watch.update(distance: playing ? ball.map { simd_distance($0, hands) } : nil,
                                                  delta: dt)
                // A throw on the play is drawn from its own clock (transfer, wind-up, release, follow-through,
                // `Baseball.throwPose`); the ball watch catches any other (a toss back in).
                let throwing = throwPose.map { Float($0.progress) } ?? watched
                var weight: Float = 0
                if i == nearest, let ball {
                    weight = Fig.reachWeight(distance: simd_distance(ball, place.world([0, Fig.hipY + Fig.shoulderUp, 0])))
                }
                figure.pose(Fig.fielding(ball: live.map(place.local), weight: weight, side: piece.glove ?? .left,
                                         throwing: throwing, run: run, stride: figure.stride, look: look))
            }
            fielders[i].figure = figure
        }
        // The pitcher's mark token lies on the board just past the cookie mound's edge: keep it on the surface.
        if let token = fielders.first?.token, let pitcher = fielders.first?.entity {
            let at = pitcher.position + pitcher.orientation.act(SIMD3<Float>(token.position.x, 0, 0))
            let y = Self.groundHeight(x: at.x, z: at.z) - pitcher.position.y
            if abs(token.position.y - y) > 0.001 { token.position.y = y }
        }
    }

    /// The catcher's oven mitt: at rest beside the plate; from 70 % of a pitch's flight it glides under where the
    /// pitch will cross; a take or a miss lands in it and it pops (when the ball reaches it, or when the call arrives
    /// if that is later, under lag, so the catch is never shown before the host says there was no hit); anything
    /// else and it goes back to rest. `playStart` is where the play began on the pitch clock.
    private func updateMitt(view: Baseball.PublicView, hit: Baseball.HitRecord?, chance: Baseball.FieldChance?,
                            playTime: Double, pitchTime: Double, playStart: Double) {
        var target = F.mittRest
        var pop: Float = 1
        func smooth(_ u: Double) -> Float {
            let c = Float(min(max(u, 0), 1))
            return c * c * (3 - 2 * c)
        }
        if let pitch = view.pitch, view.phase == .pitch || view.phase == .play {
            let catching = SpoonBallPitchPath.mitt(pitch)
            if view.phase == .pitch {
                target = simd_mix(F.mittRest, catching, SIMD3(repeating: smooth((Baseball.ringClosure(pitch, at: pitchTime) - 0.7) / 0.3)))
            } else if hit == nil, chance == nil, view.call != .foul {
                target = catching
                let age = pitchTime - max(pitch.plateTime + F.mittSeconds, playStart)
                if age >= 0, age < 0.15 { pop = 1.15 - 0.15 * Float(age / 0.15) }
            } else {
                target = simd_mix(catching, F.mittRest, SIMD3(repeating: smooth(playTime / 0.3)))
            }
        }
        if simd_distance(mitt.position, target) > 0.0005 { mitt.position = target }
        // Sized to the catcher (`SpoonBallProportions`).
        let size = pop * SpoonBallProportions.figure
        if abs(mitt.scale.x - size) > 0.0005 { mitt.scale = SIMD3(repeating: size) }

        // The catcher crouched behind the plate, its hand in the big mitt wherever it goes (shuffling across and
        // leaning in, `SpoonBallFigure.catcher`); out fielding a ball, it wears its own and the big one is put by.
        // From the toy-scale batting shot the camera is the catcher's own eyes: neither is drawn there
        // (`SpoonBallFraming.hidesCatcher`).
        let hidden = F.hidesCatcher(eye: rig.eye)
        Self.setEnabled(mitt, catcherHome && !hidden)
        if fielders.count > 1 { Self.setEnabled(fielders[1].entity, !hidden) }
        guard fielders.count > 1, var catcher = fielders[1].figure else { return }
        catcher.rig.showMitt(!catcherHome)
        if catcherHome {
            let (feet, drive) = Fig.catcher(mitt: target, spot: F.catcherSpot)
            catcher.place(Fig.Placement(feet: feet, yaw: Fig.catcherYaw, scale: Fig.catcherScale),
                          entity: fielders[1].entity, body: fielders[1].body)
            catcher.pose(drive)
            catcher.yaw = Fig.catcherYaw
            catcher.stood = feet
        }
        fielders[1].figure = catcher
    }


    /// How far forward (radians) a put-out runner's head drops as he fades (`DrawnRunner.fade`).
    static let outSlumpTilt = 0.22

    /// Draws `entity` at `fade` of full (1: no opacity component at all, so nothing extra is blended).
    private static func setFade(_ entity: Entity, _ fade: Float) {
        if fade >= 0.999 {
            if entity.components.has(OpacityComponent.self) { entity.components.remove(OpacityComponent.self) }
        } else {
            entity.components.set(OpacityComponent(opacity: max(fade, 0)))
        }
    }

    /// Runners on their bases, breaking for the next one while a fielding chance is open, or running the
    /// settled play out (an out fades away).
    private func updateRunners(_ drawn: [DrawnRunner], view: Baseball.PublicView, delta: Double,
                               feel: SpoonBallFeelWatch, now: Double, still: Bool) {
        // Each runner keeps the figure it had (by `DrawnRunner.id`); a new one takes a free figure, from a standing
        // start. Figures whose runner has gone are freed.
        if runnerIDs.count != runners.count { runnerIDs = Array(repeating: nil, count: runners.count) }
        let ids = Set(drawn.map(\.id))
        for k in runnerIDs.indices where runnerIDs[k].map({ !ids.contains($0) }) ?? false { runnerIDs[k] = nil }
        var used = Set<Int>()
        // A runner who scores steps off the field, except a home run's batter, who waits on the plate. Facing
        // along the base path, legs and arms going with how fast it runs (`BaseballClient.followedRunners`: every
        // runner run to smoothly, leaning toward the next base while the play holds them off the bag).
        for runner in drawn {
            let k: Int
            if let known = runnerIDs.firstIndex(of: runner.id), !used.contains(known) {
                k = known
            } else if let free = runnerIDs.indices.first(where: { runnerIDs[$0] == nil && !used.contains($0) }) {
                k = free
                runnerIDs[k] = runner.id
                // Who runs: the batter's person from the plate; anyone else (a runner already on when this phone
                // came in), a free teammate. Dressed now, so the figure never shows a frame as someone else.
                runnerLooks[k] = runner.start == 0 ? batterLook : spareTeammate(view: view, slot: k)
                dress(&runners[k], team: view.battingTeam, mark: nil, person: runnerLooks[k])
                runners[k].figure?.stood = nil
            } else {
                continue
            }
            used.insert(k)
            let s = runner.s
            let shown = runner.visible && (s < 4 || runner.staysHome)
            Self.setEnabled(runners[k].entity, shown)
            guard var figure = runners[k].figure else { continue }
            guard shown else {
                figure.stood = nil
                runners[k].figure = figure
                continue
            }
            let feet = Self.ground(Baseball.basePath(s))
            let (run, _) = figure.gait(feet: feet, delta: Float(delta))
            feel.footfall(id: runner.id, stride: figure.stride, run: run, feet: feet, at: now, still: still)
            let along = Baseball.basePath(min(s + 0.05, 4)) - Baseball.basePath(s)
            let yaw = figure.turn(toward: along.length > 0.01 ? Float(along.angle) : nil, delta: Float(delta))
            // A stealer sliding into the bag leans back, feet first (`Baseball.stealSlide`); one waiting for the
            // release, or held up by the play, leans forward toward the next base (`Baseball.stealLean`).
            // Put out: head down as he slows to a stop, fading away (`DrawnRunner.fade`).
            let tip = runner.lean * Baseball.stealLeanTilt - runner.slide * Baseball.stealSlideTilt
                + min(1, (1 - runner.fade) * 2) * Self.outSlumpTilt
            Self.setFade(runners[k].entity, Float(runner.fade))
            figure.place(Fig.Placement(feet: feet, yaw: yaw, tip: Float(tip),
                                       lift: Float(runner.bob), scale: SpoonBallProportions.figure),
                         entity: runners[k].entity, body: runners[k].body)
            figure.pose(Fig.fielding(ball: nil, weight: 0, side: .left, throwing: nil, run: run, stride: figure.stride,
                                     look: 0))
            runners[k].figure = figure
        }
        for i in runners.indices where !used.contains(i) {
            Self.setEnabled(runners[i].entity, false)
            runners[i].figure?.stood = nil
            runnerIDs[i] = nil
        }
        let targets = Set(drawn.compactMap(\.lit))
        for (i, ring) in runTargets.enumerated() {
            let base = i + 1
            Self.setEnabled(ring, targets.contains(base))
            if targets.contains(base) { ring.position = Self.ground(Baseball.basePosition(base % 4)) }
        }
    }

    /// The batter's spoon as this phone knows it: my own live aim and the swing it is shown for (Swing; Power's
    /// smaller bowl while a thumb holds Power; the bunt's level spoon while squared), or the swing I sent; anyone's swing
    /// once the call is in; or nil when it isn't known here (someone else's aim before they swing). A swing from a
    /// phone that only tapped (no `x`) was aimed right at the ball.
    private func spoonAim(client: BaseballClient, view: Baseball.PublicView,
                          now: Double) -> (aim: Vec2, shape: Baseball.SwingShape)? {
        // (Not a pure read: it remembers the ring of a pitch I took, once, for the call.)
        func aim(of swing: Baseball.Swing) -> (Vec2, Baseball.SwingShape) {
            guard let x = swing.x else { return (Vec2(view.pitch?.x ?? 0, view.pitch?.y ?? 0), swing.shape) }
            return (Vec2(x, swing.height), swing.shape)
        }
        let shown = client.shownSwing
        let picked = Baseball.swingShape(kind: shown, power: shown.power)
        if view.batter == client.me, view.phase == .aim || view.phase == .pitch || view.phase == .play {
            if let mine = client.mySwing { return aim(of: mine) }
            if view.phase != .play { return (client.batAim, picked) }
            // A pitch I took: the ring stays where I left it through the call.
            if view.swing == nil, view.hit == nil, view.chance == nil {
                if takenAim?.pitch != view.pitchNumber { takenAim = (view.pitchNumber, client.batAim) }
                return (takenAim?.aim ?? client.batAim, picked)
            }
        }
        if view.phase == .play, let swing = view.swing { return aim(of: swing) }
        return nil
    }

    /// The batter in the box, side-on to the plate beside the zone, and their rigid wooden spoon held in both hands
    /// (`SpoonBallSwing.pose`): the figure shuffles a little with the aim (and steps in for a far ring), the hands
    /// ride to the ring's height and the spoon lies level across the plate through the ring (lining the swing
    /// up); it cocks back over the shoulder as the swing loads (a thumb held on Power, or as the pitch comes in, so the
    /// spoon is out of the ball's way by the time it arrives), then swings round through that line. The spoon is
    /// only turned and moved, never scaled. Hidden once the ball is in play (they are a runner then).
    private func updateBatter(client: BaseballClient, view: Baseball.PublicView, now: Double, playTime: Double,
                              pitchTime: Double, delta: Double) {
        let inPlay = view.phase == .play && (view.hit != nil || view.chance != nil)
        let atBat = (view.phase == .aim || view.phase == .pitch || view.phase == .play) && !inPlay
        // The batter's own swing carries on through the first moments of the play (they become a runner after).
        let showSpoon = atBat || (inPlay && playTime < 0.35)
        Self.setEnabled(batter.entity, showSpoon)
        Self.setEnabled(spoonPivot, showSpoon)
        guard showSpoon else {
            poseAim = nil
            poseLoad = nil
            return
        }
        // The batter's mark token is never shown: a loose disc on the board beside the box read as a stray
        // control in every shot (seen on a phone in the batting and the pitching shots), and the turn strip
        // already says whose swing it is.
        if let token = batter.token { Self.setEnabled(token, false) }

        var progress: Double?
        var load: Float = 0
        let mine = view.batter == client.me
        // A bunt is no swing: squared round, the spoon is held level through the ring (the pose at the moment of
        // contact), and stays there as the ball meets it.
        let bunting = mine ? (client.mySwing?.kind == .bunt || client.isSquared)
            : view.phase == .play && view.swing?.kind == .bunt
        if bunting {
            progress = Double(SpoonBallSwing.contact)
        } else if mine, let at = client.mySwingAt {
            progress = Self.swingAtTap + (now - at) / Self.swingSeconds
        } else if view.phase == .play, view.swing != nil {
            progress = Self.swingAtTap + playTime / Self.swingSeconds
        } else {
            if view.phase == .pitch, let pitch = view.pitch {
                // Drawing back as the ball comes in: a readable count-in, and the spoon leaves the zone clear.
                let c = Baseball.ringClosure(pitch, at: pitchTime)
                load = Float(min(max((c - 0.2) / 0.5, 0), 1))
            }
            if mine, client.shownSwing == .power {
                // A thumb on Power: cocked further back while waiting.
                load = max(load, 0.6)
            }
        }
        // Waiting, the load is eased (fitted, it moves the hands and the spoon's tilt, so a take never snaps them
        // back); swinging, it plays no part.
        if progress == nil {
            load = SpoonBallSwing.easedLoad(poseLoad, toward: load, delta: delta)
            poseLoad = load
        } else {
            poseLoad = nil
        }
        // The ring this phone knows (the middle of the zone when it doesn't know the aim yet): eased while I drag
        // (about 90 % of the way in a tenth of a second), but snapped once the swing is under way, since someone
        // else's aim arrives with their swing, a few milliseconds before the spoon meets it.
        let target = spoonAim(client: client, view: view, now: now)?.aim ?? .zero
        let aim = SpoonBallSwing.easedAim(poseAim, toward: target, delta: delta, swung: progress != nil)
        poseAim = aim
        let pose = SpoonBallSwing.pose(aim: aim, kind: SpoonBallPieces.kind(team: view.battingTeam), difficulty: view.level,
                                       load: load, progress: progress)
        if simd_distance(batter.entity.position, pose.feet) > 0.0005 { batter.entity.position = pose.feet }
        batter.entity.orientation = simd_quatf(angle: F.batterTurn, axis: [0, 1, 0])
        // Leaning about the world's z (in the piece's turned frame), so the body and the hands go straight in.
        batter.body.orientation = simd_quatf(angle: -pose.lean, axis: SpoonBallSwing.leanAxis)
        // Both hands on the handle, bending to reach it, the chest turning with the swing
        // (`SpoonBallFigure.batting`).
        batter.figure?.pose(Fig.batting(pose))
        if simd_distance(spoonPivot.position, pose.hands) > 0.0001 { spoonPivot.position = pose.hands }
        // Yaw, then tilt, then roll about the spoon's own length: `SpoonBallSwing.Pose.rotation`.
        spoonPivot.orientation = simd_quatf(angle: pose.yaw, axis: [0, 1, 0]) * simd_quatf(angle: pose.tilt, axis: [0, 0, 1])
            * simd_quatf(angle: pose.roll, axis: [1, 0, 0])
    }

    // MARK: Ball

    /// What the tomato is doing this frame.
    private enum BallMode {
        case hidden
        case inHand(SIMD3<Float>)
        /// In from the hand and, once past the plate (a take or a miss), on into the catcher's mitt.
        case pitch(Baseball.PitchRecord, time: Double)
        /// My hit, before the host's play arrives: off the spoon along the preview line.
        case preview(Baseball.BattedBall, contact: SIMD3<Float>, since: Double)
        case play(Baseball.HitRecord, covers: Baseball.LiveCovers?, time: Double, contact: SIMD3<Float>, lead: Lead?)
        /// On its way to a fielding chance's glove, then waiting there for the call, or lifted into the throwing
        /// hand while a throw is picked (`choice`).
        case chance(Baseball.FieldChance, choice: Baseball.ThrowChoice?, time: Double, contact: SIMD3<Float>, lead: Lead?)
        case foul(SIMD3<Float>, side: Float, time: Double)
        /// A foul pop-up nobody caught: on along its flight past the glove (`Baseball.missedFoulBall`).
        case missedFoul(Baseball.FieldChance, time: Double, contact: SIMD3<Float>, lead: Lead?)
        /// A pitch let go by with runners stealing: into the mitt, then the catcher's throw to the bag
        /// (`Baseball.StealThrow`), on the pitch clock.
        case steal(Baseball.StealThrow, pitch: Baseball.PitchRecord, time: Double)
    }

    /// What this phone drew before the host's play view arrived, blended into the play over `handOffSeconds`
    /// from that arrival (`arrived`, play-clock seconds), so the ball eases onto the host's line instead of
    /// snapping to it.
    private struct Lead {
        enum Path {
            /// My own hit: the preview flight off the spoon.
            case preview(Baseball.BattedBall)
            /// Someone else's: the pitch as this phone drew it (the play clock plus `offset` is the pitch clock).
            case pitch(Baseball.PitchRecord, offset: Double)
        }
        var path: Path
        var arrived: Double
    }

    /// Seconds over which the host's play takes over from what this phone drew before it arrived.
    static let handOffSeconds = 0.25

    /// My own hit eases off the preview flight I was already drawing; anyone else's eases from where this phone had
    /// the pitch when the play arrived (just past the plate) onto the hit leaving the spoon. None when the ball had
    /// already gone into the mitt here (a slow link): the hit then starts fresh at the spoon, with its burst.
    private func lead(client: BaseballClient, view: Baseball.PublicView, pitch: Baseball.PitchRecord) -> Lead? {
        let arrived = client.playViewDelay
        if view.batter == client.me, let preview = client.myPreview {
            guard arrived > 0 else { return nil }
            return Lead(path: .preview(preview), arrived: arrived)
        }
        let offset = client.playStartOnPitchClock
        guard offset - pitch.plateTime < F.mittSeconds else { return nil }
        return Lead(path: .pitch(pitch, offset: offset), arrived: arrived)
    }

    private func ballMode(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                          chance: Baseball.FieldChance?, now: Double, playTime: Double, motionTime: Double,
                          pitchTime: Double) -> BallMode {
        switch view.phase {
        case .aim:
            return .inHand(F.handSpot)
        case .pitch:
            guard let pitch = view.pitch else { return .hidden }
            if client.myContact != nil, let at = client.mySwingAt, let preview = client.myPreview {
                return .preview(preview, contact: contactPoint(pitch), since: now - at)
            }
            return .pitch(pitch, time: pitchTime)
        case .play:
            guard let pitch = view.pitch else { return .hidden }
            let contact = contactPoint(pitch)
            let before = lead(client: client, view: view, pitch: pitch)
            if let hit { return .play(hit, covers: view.run?.covers, time: motionTime, contact: contact, lead: before) }
            if let chance {
                return .chance(chance, choice: view.throwChoice, time: playTime, contact: contact, lead: before)
            }
            // Carried on from the glove like a fair ball dropped (`motionTime`, `BaseballClient.settleAnchor`).
            if let foul = view.foul { return .missedFoul(foul, time: motionTime, contact: contact, lead: before) }
            if view.call == .foul {
                let early = (view.swing?.time ?? pitch.plateTime) < pitch.plateTime
                return .foul(contact, side: early ? -1 : 1, time: playTime)
            }
            // A steal settled on the pitch: into the mitt, then the catcher's throw.
            if let steal = view.steal, steal.ends != nil, let thrown = Baseball.stealThrow(steal, pitch: pitch) {
                return .steal(thrown, pitch: pitch, time: pitchTime)
            }
            // A take or a miss: the pitch carries on along the path this phone was already drawing, into the mitt.
            return .pitch(pitch, time: pitchTime)
        case .switchSides, .over:
            return .hidden
        }
    }

    /// The ball's drawn scale at the plate in the current shot (`plateBallScale` in the batting shot, 1 in the
    /// others), before any far boost.
    private var plateScale: Float { F.ballScale(distance: 0, behindPlate: rig.behindPlate) }

    /// Where the pitch meets the plate (and the spoon), as drawn: never sunk into the plate.
    private func contactPoint(_ pitch: Baseball.PitchRecord) -> SIMD3<Float> {
        SpoonBallPitchPath.plate(pitch, ballScale: plateScale)
    }

    /// A ball-in-play point (field position and height above the ground) in the world, eased out of the contact
    /// point over its first 0.3 s so the ball leaves the spoon where the spoon met it. Near the wall the tomato is
    /// moved so its edge meets the chocolate when the rules' ball does (`SpoonBallFraming.drawnSpot`).
    private static func inPlay(_ p: Vec2, _ h: Double, t: Double, contact: SIMD3<Float>) -> SIMD3<Float> {
        let w = F.world(F.drawnSpot(p), height: 0)
        var point = SIMD3<Float>(w.x, groundHeight(x: w.x, z: w.z) + F.ballRadius + F.drawnHeight(h), w.z)
        let blend = max(0, 1 - Float(t) / 0.3)
        if blend > 0 {
            let start = SIMD3<Float>(0, groundHeight(x: 0, z: 0) + F.ballRadius + F.drawnHeight(1), 0)
            point += (contact - start) * blend * blend
        }
        return point
    }

    /// The pitch on this phone's pitch clock (`SpoonBallPitchPath`): drawn back in the hand through the wind-up,
    /// out of the hand along its flight, then on into the mitt, one smooth curve. `now` is false for the trail,
    /// which has nothing to draw while the ball is still in the pitcher's hand.
    private func pitchPosition(_ pitch: Baseball.PitchRecord, at time: Double, now: Bool) -> SIMD3<Float>? {
        guard time > Baseball.windup || now else { return nil }
        return SpoonBallPitchPath.drawn(pitch, at: time, ballScale: plateScale)
    }

    /// `play` eased in from what this phone drew before the host's play arrived (`lead`), over `handOffSeconds`.
    private func handOff(_ play: SIMD3<Float>, lead: Lead?, contact: SIMD3<Float>, at t: Double) -> SIMD3<Float> {
        guard let lead, t < lead.arrived + Self.handOffSeconds else { return play }
        let before: SIMD3<Float>
        switch lead.path {
        case let .preview(ball):
            let (p, h) = Baseball.previewFlight(ball, at: t)
            before = Self.inPlay(p, h, t: t, contact: contact)
        case let .pitch(pitch, offset):
            guard let drawn = pitchPosition(pitch, at: t + offset, now: true) else { return play }
            before = drawn
        }
        let u = Float(min(max((t - lead.arrived) / Self.handOffSeconds, 0), 1))
        let w = u * u * (3 - 2 * u)
        return before + (play - before) * w
    }

    /// The ball's position `ago` seconds before now in `mode` (nil: not out yet, or hidden).
    private func ballAt(_ mode: BallMode, ago: Double) -> SIMD3<Float>? {
        switch mode {
        case .hidden:
            return nil
        case .inHand(let p):
            return ago == 0 ? p : nil
        case let .pitch(pitch, time):
            return pitchPosition(pitch, at: time - ago, now: ago == 0)
        case let .preview(ballLine, contact, since):
            let t = since - ago
            guard t >= 0 else { return ago == 0 ? contact : nil }
            let (p, h) = Baseball.previewFlight(ballLine, at: t)
            return Self.inPlay(p, h, t: t, contact: contact)
        case let .play(hit, covers, time, contact, lead):
            let t = time - ago
            guard t >= 0 else { return nil }
            let (p, h) = Baseball.ballInPlay(hit, covers: covers, at: t)
            return handOff(Self.inPlay(p, h, t: t, contact: contact), lead: lead, contact: contact, at: t)
        case let .chance(chance, choice, time, contact, lead):
            let t = time - ago
            guard t >= 0 else { return nil }
            // To the glove, then at the glove waiting for the call (a little juggle), or lifted into the hand for
            // the throw (`Baseball.openChanceBall`).
            let (p, h) = Baseball.openChanceBall(chance, choice: choice, at: t)
            if t <= chance.time {
                return handOff(Self.inPlay(p, h, t: t, contact: contact), lead: lead, contact: contact, at: t)
            }
            return Self.inPlay(p, h, t: t, contact: contact)
        case let .missedFoul(chance, time, contact, lead):
            let t = time - ago
            guard t >= 0 else { return nil }
            let (p, h) = Baseball.missedFoulBall(chance, at: t)
            return handOff(Self.inPlay(p, h, t: t, contact: contact), lead: lead, contact: contact, at: t)
        case let .foul(plate, side, time):
            let t = Float(max(0, time - ago))
            // Popped up and off to the side, out of the picture (never back at the batting camera, 22 behind).
            return SIMD3<Float>(plate.x + side * 14 * t, plate.y + 11 * t - 7 * t * t, plate.z + 4 * t)
        case let .steal(thrown, pitch, time):
            let t = time - ago
            // The pitch into the mitt, lifted out of it into the popped-up catcher's hand, then thrown.
            guard let mitt = pitchPosition(pitch, at: t, now: ago == 0) else { return nil }
            guard let ball = Baseball.stealBall(thrown, at: t) else { return mitt }
            let field = Self.inPlay(ball.position, ball.height, t: 1, contact: mitt)
            return field + (mitt - field) * Float(ball.mitt)
        }
    }

    /// Places the tomato, its trail, shadow and the contact burst; returns its position (nil when hidden).
    private func updateBall(_ mode: BallMode, view: Baseball.PublicView, client: BaseballClient, now: Double,
                            playTime: Double, delta: Double) -> SIMD3<Float>? {
        var visible = true
        if case let .pitch(pitch, t) = mode, t - pitch.plateTime >= F.mittSeconds { visible = false }
        var position = visible ? ballAt(mode, ago: 0) : nil
        // Not on top of the camera where the catcher isn't drawn (`SpoonBallFraming.drawsBall`): a pitch let go by
        // flies on under the picture.
        if let p = position, !F.drawsBall(at: p, eye: rig.eye) { position = nil }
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
            let boost = F.ballScale(distance: simd_distance(position, rig.eye), behindPlate: rig.behindPlate,
                                    minimum: rig.ballMinimum)
            // A quick squash the moment the spoon meets it.
            var squash = SIMD3<Float>(1, 1, 1)
            if let age = contactAge(view: view, client: client, now: now, playTime: playTime), age < 0.1 {
                squash = [1.18, 0.82, 1.18]
            }
            ball.scale = squash * boost
            if let before = ballAt(mode, ago: 0.03) { moving = simd_distance(before, position) > 0.02 }
            if moving, !held {
                // A pitch turns about its own spin axis at its own rate (backspin, sidespin, a lazy tumble), so the
                // tomato's stem shows which pitch is coming. Turned on from where it is each frame, so a new axis
                // (at the release, at contact) changes how it turns, never where it is pointing.
                var axis = SIMD3<Float>(1, 0, 0), rate: Float = 14
                if pitched, case let .pitch(pitch, _) = mode, let a = Baseball.PitchFlight.spinAxis(pitch.kind) {
                    axis = SIMD3(Float(a.x), Float(a.y), Float(a.z))
                    rate = Float(pitch.kind.spinRate)
                }
                let turn = simd_quatf(angle: Float(delta) * rate, axis: axis)
                tomato.orientation = simd_normalize(turn * tomato.orientation)
            }
            let ground = Self.groundHeight(x: position.x, z: position.z)
            if pitched {
                // Straight down under the ball (the key light's own shadow falls off to the side), so it runs along
                // the board to the plate and lands in the plate's well as the ball crosses.
                let out = (position.x * position.x + position.z * position.z).squareRoot()
                let height = out <= F.plateWellRadius ? F.plateWellTop : out <= F.plateRadius ? F.plateRimTop : ground
                pitchShadow.position = [position.x, height + 0.03, position.z]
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
            let size = F.ballScale(distance: simd_distance(p, rig.eye), behindPlate: rig.behindPlate,
                                   minimum: rig.ballMinimum) * (1 - 0.09 * Float(k + 1))
            bead.scale = [size, size, size]
            lastBead = p
        }

        // The contact burst at the plate: at once on my phone, when the play arrives on everyone else's.
        if let age = contactAge(view: view, client: client, now: now, playTime: playTime), age < 0.35,
           let pitch = view.pitch {
            Self.setEnabled(burst, true)
            let quality = Float(view.contact ?? Int((client.myContact?.quality ?? 0.5) * 100)) / 100
            // Smaller in the batting shot, like the ball: a full burst would fill the zone.
            let r = Float(age / 0.35) * (1.4 + 2.6 * quality) * F.zoneUnit
                * F.ballScale(distance: 0, behindPlate: rig.behindPlate)
            burst.scale = [r, r, r]
            burst.position = contactPoint(pitch)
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
    /// once the call is in); where the pitch's middle crossed, once it has; the batter's spoon (its bowl, lit
    /// where a swing met the ball, dimmed after a miss); the closing ring and its pip at the ball; and, when the
    /// ball's middle went by outside the bowl, the line from the bowl's edge to it (`SpoonBallSpoonMark`).
    private func updateZone(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                            chance: Baseball.FieldChance?, now: Double, playTime: Double, pitchTime: Double) {
        let callShowing = view.phase == .play && hit == nil && chance == nil
        // The swing's result on the spoon: mine at once, anyone's once the play is in.
        var swung: Baseball.Swing?
        if view.batter == client.me, let mine = client.mySwing { swung = mine }
        if swung == nil, view.phase == .play, let swing = view.swing { swung = swing }
        var result: SpoonBallSpoonMark.Result?
        if let swung, let pitch = view.pitch, swung.pitch == pitch.number {
            result = SpoonBallSpoonMark.result(pitch: pitch, swing: swung, difficulty: view.level)
        }
        // A hit lights the part of the spoon it met for a moment, the zone held up meanwhile (the play's view can
        // arrive at once on a solo game, and the shot holds a moment longer itself).
        var flash: Double?
        if let result, result.isHit, let age = contactAge(view: view, client: client, now: now, playTime: playTime),
           age >= 0, age < SpoonBallSpoonMark.flashSeconds {
            flash = 1 - age / SpoonBallSpoonMark.flashSeconds
        }
        Self.setEnabled(zoneFrame, view.phase == .aim || view.phase == .pitch || callShowing || flash != nil)
        let ballSize = plateScale
        /// A zone point on the plane, `lift` in front of it, never lower than a ball there could be drawn.
        func onPlane(_ p: Vec2, lift: Float, floor: Bool = false) -> SIMD3<Float> {
            let y = F.zoneY + Float(p.y) * F.zoneScale
            return [Float(p.x) * F.zoneScale, floor ? SpoonBallPitchPath.floored(y, ballScale: ballSize) : y, lift]
        }
        var aim: Vec2?
        if view.pitcher == client.me {
            if view.phase == .aim { aim = client.aimTarget }
            if view.phase == .pitch, let pitch = view.pitch { aim = Vec2(pitch.aimX, pitch.aimY) }
        }
        if callShowing, let pitch = view.pitch { aim = Vec2(pitch.aimX, pitch.aimY) }
        Self.setEnabled(aimDot, aim != nil)
        if let aim {
            aimDot.position = onPlane(aim, lift: 0.13)
            // Sized for this camera (`SpoonBallFraming.aimMarkRadius`; exactly as built today).
            let size = F.aimMarkRadius(distance: simd_distance(aimDot.position, rig.eye), fieldOfView: rig.fieldOfView)
                / F.aimMarkDrawn
            if abs(aimDot.scale.x - size) > 0.0005 { aimDot.scale = SIMD3<Float>(repeating: size) }
        }
        // The pitcher's preview of the pitch being aimed (`SpoonBallPitchPreview`): their own phone, while aiming.
        let preview = SpoonBallPitchPreview.shown(view: view, me: client.me, kind: client.pitchKind,
                                                  target: client.aimTarget)
        for (k, dot) in previewDots.enumerated() {
            guard k < preview.count else {
                Self.setEnabled(dot, false)
                continue
            }
            Self.setEnabled(dot, true)
            let p = preview[k]
            if simd_distance(dot.position, p) > 0.0001 { dot.position = p }
            let r = SpoonBallPitchPreview.dotRadius(distance: simd_distance(p, rig.eye), fieldOfView: rig.fieldOfView)
            if abs(dot.scale.x - r) > 0.0001 { dot.scale = SIMD3<Float>(repeating: r) }
        }

        // Where the pitch crossed: through any ball, strike, miss or foul call, and from the moment it passes me.
        var crossed: Vec2?
        var passed = false
        if let pitch = view.pitch {
            if callShowing { crossed = Vec2(pitch.x, pitch.y) }
            if view.phase == .pitch, client.myContact == nil, Baseball.ringClosure(pitch, at: pitchTime) >= 1 {
                crossed = Vec2(pitch.x, pitch.y)
                passed = true
            }
        }
        Self.setEnabled(crossMark, crossed != nil)
        if let crossed {
            crossMark.position = onPlane(crossed, lift: 0.1, floor: true)
            // The ball's own size in this shot.
            if abs(crossMark.scale.x - ballSize) > 0.001 { crossMark.scale = [ballSize, ballSize, 1] }
        }

        // The spoon: mine while I bat (it follows my thumb, its bowl Power's smaller one or the bunt's wide level one
        // the moment I pick), everyone's once the call is in. Through a call it is frozen where the swing (or the
        // take) left it.
        let ring = zoneFrame.isEnabled ? spoonAim(client: client, view: view, now: now) : nil
        Self.setEnabled(spoonRing, ring != nil)
        if let ring {
            let p = F.aimWorld(ring.aim)
            if simd_distance(spoonRing.position, p) > 0.0001 { spoonRing.position = p }
            // The bowl and its neck are the rules' hit area at the match's level (`Baseball.reachRadii`,
            // `Baseball.neckHit`), exactly: the ball's middle on them is a hit in time. Inside it, the sweet spot.
            let r = F.aimRadii(ring.shape, difficulty: view.level)
            let scale = SIMD3<Float>(r.x, r.y, 1)
            if simd_distance(spoonRingOval.scale, scale) > 0.0001 { spoonRingOval.scale = scale }
            let s = F.perfectOvalRadius(view.level)
            if abs(sweetSpot.scale.x - s) > 0.0001 {
                sweetSpot.scale = [s, s, 1]
                sweetFlash.scale = [s, s, 1]
            }
            // A miss (or a take) dims the bowl where it was swung; a hit lights the part of it that met the ball.
            let dimmed = (result.map { !$0.isHit } ?? false) || (callShowing && swung == nil)
            let fade: Float = dimmed ? SpoonBallSpoonMark.missedBowl : 1
            if spoonFade != fade {
                spoonFade = fade
                spoonRingOval.components.set(OpacityComponent(opacity: fade))
            }
            let lit = flash.map { Float($0) }
            Self.setEnabled(sweetFlash, lit != nil && result == .sweetSpot)
            Self.setEnabled(bowlFlash, lit != nil && result == .bowl)
            Self.setEnabled(endFlash, lit != nil && (result?.end ?? 0) != 0)
            if let lit, let result {
                let on: Entity = result == .sweetSpot ? sweetFlash : result == .bowl ? bowlFlash : endFlash
                on.components.set(OpacityComponent(opacity: lit))
                if result.end != 0 { endFlash.position = [Float(result.end) * 0.66, 0, 0] }
            }
        }

        // Where the spoon was against where the ball's middle went: on a miss, a foul or a take with the ball's
        // middle outside the bowl, a chalk line from the bowl's edge (never across the bowl) to the ball's print
        // (not while a swing of mine that met the ball is on its way out).
        var missed: (from: SIMD3<Float>, to: SIMD3<Float>)?
        if let ring, let crossed, callShowing || (passed && client.mySwing != nil) {
            let radii = SpoonBallSpoonMark.bowlRadii(ring.shape, difficulty: view.level)
            let edge = SpoonBallSpoonMark.edge(of: ring.aim, radii: radii, toward: crossed)
            let from = onPlane(edge, lift: 0.13), to = onPlane(crossed, lift: 0.13, floor: true)
            if edge != crossed, simd_distance(from, to) > 0.05 { missed = (from, to) }
        }
        Self.setEnabled(missLine, missed != nil)
        if let missed {
            let d = missed.to - missed.from
            missLine.position = missed.from
            missLine.orientation = simd_quatf(angle: atan2(d.y, d.x), axis: [0, 0, 1])
            missLine.scale = [simd_length(d), 1, 1]
        }

        // The closing ring sits at the ball's current zone position (where it is now, never where it will end
        // up) and closes to the ball's size exactly as it crosses; the zone lights up butter at the moment to
        // let go. Both stop once I have swung.
        var closing: (point: Baseball.PitchPoint, depth: Double)?
        var glow: Float = 0
        if view.phase == .pitch, let pitch = view.pitch, client.mySwing == nil {
            let c = Baseball.ringClosure(pitch, at: pitchTime)
            if c >= F.closingRingFrom, c < 1.12 { closing = (Baseball.pitchPoint(pitch, at: pitchTime), c) }
            if c >= 0 { glow = F.zoneGlow(closure: c, flight: pitch.flight, difficulty: view.level) }
        }
        Self.setEnabled(closingRing, closing != nil)
        if let closing {
            // Past the plate the ring stays where the ball crossed, and fades.
            let at = closing.depth >= 1 ? crossed ?? Vec2(closing.point.x, closing.point.y) : Vec2(closing.point.x, closing.point.y)
            var ringAt = onPlane(at, lift: 0.14, floor: true)
            // On its way, the ring sits round the ball as this camera sees it: where the line from the eye through
            // the ball meets the zone's plane. (At the ball's zone position it sat well above or beside the ball for
            // most of the flight, under the HUD at times, and only met it in the last quarter-second: John's video.)
            // The ball's drawn radius as it looks on the ring's plane, so the ring's inner edge meets its edge on
            // screen exactly as it crosses (`F.closingRingRadius`).
            var ballOnPlane = F.ballRadius * plateScale
            if closing.depth < 1, let pitch = view.pitch, let ball = pitchPosition(pitch, at: pitchTime, now: true) {
                let d = ball - rig.eye
                if abs(d.z) > 1e-4 {
                    let t = (ringAt.z - rig.eye.z) / d.z
                    if t > 0 {
                        ringAt = rig.eye + d * t
                        ballOnPlane = F.ballRadius * t * F.ballScale(distance: simd_distance(ball, rig.eye),
                                                                     behindPlate: rig.behindPlate,
                                                                     minimum: rig.ballMinimum)
                    }
                }
            }
            closingRing.position = ringAt
            let r = F.closingRingRadius(depth: closing.depth, ball: ballOnPlane)
            closingRing.scale = [r, r, 1]
            let opacity = closing.depth <= 1 ? F.closingRingOpacity(depth: closing.depth)
                : max(0, 1 - Float(closing.depth - 1) / 0.12)
            closingRing.components.set(OpacityComponent(opacity: opacity))
            Self.setEnabled(closingButter, glow >= 0.99)
            Self.setEnabled(closingChalk, glow < 0.99)
            // The pip on the ball's middle, just in front of the ring.
            closingPip.position = closingRing.position + [0, 0, 0.02]
            closingPip.components.set(OpacityComponent(opacity: opacity))
        }
        Self.setEnabled(closingPip, closing != nil)
        Self.setEnabled(zoneGlow, glow > 0.01)
        if glow > 0.01 { zoneGlow.components.set(OpacityComponent(opacity: glow)) }
        Self.setEnabled(hairlineButter, glow >= 0.99)
        Self.setEnabled(hairlineChalk, glow < 0.99)
    }

    /// The glove's timing ring during a fielding chance, and the rings of light that spread on contact and on a
    /// catch.
    private func updateRings(client: BaseballClient, view: Baseball.PublicView, hit: Baseball.HitRecord?,
                             chance: Baseball.FieldChance?, now: Double, playTime: Double, motionTime: Double,
                             pitchTime: Double) {
        // The glove spot: from the start of the play to just after the ball arrives.
        let glove = chance ?? hit?.chance
        var gloveClosure: Double?
        if let glove, view.phase == .play,
           playTime < glove.time + Baseball.catchLate(glove, window: glove.window) + 0.25 {
            gloveClosure = playTime / max(glove.time, 0.01)
        }
        Self.setEnabled(gloveRing, gloveClosure != nil)
        Self.setEnabled(gloveApproach, gloveClosure.map { $0 < 1.1 } ?? false)
        if let glove, let c = gloveClosure {
            // Where the ball is drawn reaching the glove (`drawnSpot`: moved only right at the wall).
            let w = F.world(F.drawnSpot(glove.point), height: 0)
            let at = SIMD3<Float>(w.x, Self.groundHeight(x: w.x, z: w.z), w.z)
            // A lay-out's tighter timing (`Baseball.layoutWindow`) shows as a tighter circle once the run is fixed.
            let tight = playTime >= Baseball.chaseBandOpens(glove)
                && Baseball.laysOut(route: client.drawnRoute, chance: glove)
            let base = Self.gloveRingRadius * (tight ? Self.layoutRingScale : 1)
            gloveRing.position = at
            gloveRing.scale = [base, 1, base]
            gloveApproach.position = at
            let r = F.ringRadius(closure: c, base: base)
            gloveApproach.scale = [r, 1, r]
            gloveApproach.components.set(OpacityComponent(opacity: c <= 1 ? 0.4 + 0.6 * Float(c) : max(0, 1 - Float(c - 1) / 0.1)))
        }

        // Running to the ball: the fly's landing shadow, firming up as it comes down, or the grounder's lane.
        var steered: Baseball.FieldChance?
        if let glove, glove.by != nil, let c = gloveClosure, c < 1 { steered = glove }
        Self.setEnabled(landingShadow, steered.map { $0.hang > 0 } ?? false)
        if let steered, steered.hang > 0 {
            landingShadow.position = Self.ground(steered.point) + [0, 0.03, 0]
            let u = Float(min(1, max(0, playTime / max(steered.time, 0.01))))
            landingShadow.scale = SIMD3<Float>(repeating: 1.4 - 0.4 * u)
            landingShadow.components.set(OpacityComponent(opacity: 0.45 + 0.55 * u))
        }
        let lane = steered.flatMap { $0.hang > 0 ? nil : $0 }
        for (k, dot) in laneDots.enumerated() {
            Self.setEnabled(dot, lane != nil)
            guard let lane else { continue }
            // Evenly along the lane, stopping short of the glove ring.
            let u = (Double(k) + 1) / Double(Self.laneDotCount + 1)
            let end = lane.point * max(0, 1 - Double(Self.gloveRingRadius) / max(lane.point.length, 0.01))
            dot.position = Self.ground(end * u) + [0, 0.03, 0]
        }

        // (Contact lights the spoon where it met the ball, in `updateZone`, with the feel's flash spot; no ring of
        // light spreads over the zone any more.)

        // The ring of light on the table at the glove, on a catch.
        var caught: (centre: SIMD3<Float>, age: Double)?
        if let glove, let made = client.myCatchMade, made, let at = client.myCatchAt, now - at < 0.45 {
            let w = F.world(F.drawnSpot(glove.point), height: 0)
            caught = (SIMD3<Float>(w.x, Self.groundHeight(x: w.x, z: w.z), w.z), now - at)
        } else if let hit, let glove = hit.chance, hit.fielded == true, client.myCatch == nil,
                  motionTime >= glove.time, motionTime - glove.time < 0.45 {
            // Timed on the drawn play (held at the glove when the call is late), so it rings as the ball is caught.
            let w = F.world(F.drawnSpot(glove.point), height: 0)
            caught = (SIMD3<Float>(w.x, Self.groundHeight(x: w.x, z: w.z), w.z), motionTime - glove.time)
        }
        // A home run: a ring spreads on the cloth where it lands (the wall it cleared stays put).
        var landingScale: Float = 1
        if let hit, hit.kind == .homeRun {
            let age = playTime - hit.hang
            if age >= 0, age < 0.45 {
                let w = F.world(Baseball.landingSpot(hit), height: 0)
                caught = (SIMD3<Float>(w.x, Self.groundHeight(x: w.x, z: w.z), w.z), age)
                landingScale = 1.8
            }
        }
        Self.setEnabled(shock, caught != nil)
        if let caught {
            let u = Float(caught.age / 0.45)
            let r = Self.gloveRingRadius * landingScale * (1 + 1.6 * u)
            shock.position = caught.centre
            shock.scale = [r, 1, r]
            shock.components.set(OpacityComponent(opacity: 1 - u))
        }
    }

    /// The landing shadow's size and how many chalk dots mark a grounder's lane.
    static let landingShadowRadius: Float = 1.8
    static let laneDotCount = 10

    // MARK: Mapping

    /// A field point standing on whatever is there: the cookie mound, the bread board, the cloth or the counter.
    static func ground(_ p: Vec2) -> SIMD3<Float> {
        let w = F.world(p, height: 0)
        return [w.x, groundHeight(x: w.x, z: w.z), w.z]
    }

    /// The surface height at world (x, z): the cookie mound, the bread board, the cloth or the counter (the board
    /// and the cloth are squares turned 45 degrees). Shared with the feel (`SpoonBallFeel.groundHeight`, tested),
    /// so its puffs and calls sit on the same table.
    static func groundHeight(x: Float, z: Float) -> Float { SpoonBallFeel.groundHeight(x: x, z: z) }

    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }
}
#endif
