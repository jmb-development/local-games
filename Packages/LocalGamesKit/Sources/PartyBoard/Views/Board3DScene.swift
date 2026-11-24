#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI
import RealtimeKit

/// The camera choices the player made: `zoomOverride` nil for the automatic camera, else a zoom from 0 (the
/// automatic shot) to 1 (the whole board), set by a pinch or the whole-board button; `pan` how far they slid the
/// table with a drag (x, z cm). Both are cleared when the turn passes on and when their own roll or fork needs
/// the composed shot. Also carries the edge cues for pieces the camera does not show and for the road ahead past
/// the roll shot (only the cue layer reads them, so a cue moving re-draws nothing else).
@Observable
@MainActor
final class BoardCameraControl {
    var zoomOverride: Double?
    var pan: SIMD2<Double>?
    var cues: [BoardCue] = []
    var pathCues: [BoardPathCue] = []

    /// Looking somewhere of their own choosing (zoomed or slid away from the automatic shot).
    var isLookingAround: Bool { zoomOverride != nil || pan != nil }

    /// Back to the automatic shot.
    func follow() {
        if zoomOverride != nil { zoomOverride = nil }
        if pan != nil { pan = nil }
    }
}

/// A piece off screen (or under the HUD): its player and where its cue sits.
struct BoardCue: Identifiable, Equatable {
    let id: PlayerID
    let cue: BoardEdgeCue
}

/// The road ahead going on past the roll shot: the space it leads to and where its cue sits.
struct BoardPathCue: Identifiable, Equatable {
    let id: Int
    let cue: BoardEdgeCue
}

/// What the 3D board shows, taken from the public view. Equatable, so the scene only reacts to real changes.
struct BoardSceneInput: Equatable {
    var seats: [PartyBoard.SeatView]
    var turn: PlayerID?
    var phase: PartyBoard.Phase
    var die: Int?
    var rollSeq: Int
    var path: [Int]
    var pathSeq: Int
    /// During a fork: the next space of each option and the space the choice is made from.
    var forkOptions: [Int]?
    var forkFrom: Int?
    var noteSeq: Int?
    var noteTone: PartyBoard.Tone?
    var me: PlayerID
    var players: [PlayerInfo]

    init(view: PartyBoard.PublicView, me: PlayerID, players: [PlayerInfo]) {
        seats = view.seats
        turn = view.turn
        phase = view.phase
        die = view.die
        rollSeq = view.rollSeq
        path = view.path
        pathSeq = view.pathSeq
        forkOptions = view.phase == .fork ? view.forkOptions : nil
        forkFrom = view.phase == .fork ? (view.path.last ?? view.turn.flatMap { view.seat($0)?.space }) : nil
        noteSeq = view.note?.seq
        noteTone = view.note?.tone
        self.me = me
        self.players = players
    }
}

/// The Placemat Party board as a 3D kitchen table, built once from the shared kitchen kit and kept for the whole
/// match (the board screen comes and goes around minigames; this object and its entities stay). A linen placemat
/// lies on a wooden table with crockery round it; the spaces are glazed tiles, each kind in its own shape and
/// colour with its symbol printed on top; the Cutlery Bridge is a table knife, the Sugar Bowl and the Tip Jar
/// stand by their spaces and a toaster by its own. Pieces are the players' own characters (`BoardPiece3D`: the
/// kitchen games' toy person on a stand in their colour with their mark), moved (never rebuilt) every rendered
/// frame: they hop space by space along the host's path, glide
/// aside when they share a space, and squash a little as they land. The die tumbles over the mover's head before
/// they set off, clear of it, then docks in the status row (`BoardStatusRow`) for the move.
///
/// The camera keeps the mover in the middle of the part of the screen the HUD leaves free, two thirds of the way
/// down, and turns round the table so the road ahead runs up the screen: at the roll with the next six spaces
/// above them, during a move following the piece space by space (a little ahead of it), at a fork with both ways,
/// at the landing. A change of shot is a short glide (`BoardCameraGlide`). The tiles turn with the camera so their
/// symbols stay upright, and the lights keep their place relative to it. Pieces it does not show, and a side
/// branch past what a roll shot could hold, get a cue on the edge of the free area. A pinch, a drag or the
/// whole-board button looks elsewhere until the next turn or the player's own decision. The mover stands at the
/// front of anyone sharing their space, with their name card on the table in front of their feet. The board stands
/// in a four-walled kitchen (`KitchenRoom`) and follows the graphics tier through the kit. See
/// `PartyBoard+Board3D.swift` for the layout and camera maths.
@MainActor
final class Board3DScene {
    // Lazy, so a throwaway instance (SwiftUI re-evaluates `@State` defaults) allocates no entities.
    private(set) lazy var root = Entity()
    var subscription: EventSubscription?
    /// The `Board3DView` showing the board now, and the anchor that view hangs `root` from. The board is built
    /// once a match and moves to a new view each time it comes back after a minigame or bake-off, and SwiftUI can
    /// tear the old view down (its `onDisappear`, and RealityKit emptying its content) after the new one has
    /// appeared. Hanging `root` from a per-view anchor, rather than adding it to the content itself, keeps that
    /// late clean-up from pulling the board off the new screen (the blank board after a minigame), and only the
    /// owner may detach.
    private(set) var owner: UUID?
    private(set) var anchor: Entity?
    /// A tap on a fork option tile (its space id).
    var onTapSpace: ((Int) -> Void)?

    /// The zoom the player chose (pinch or the whole-board button) and the edge cues; the HUD watches it.
    let control = BoardCameraControl()
    /// The zoom on screen now (0 the automatic shot ... 1 whole board), for pinches to start from.
    var zoom: Double { control.zoomOverride ?? 0 }
    /// Reduce Motion: no squash, stretch or lean on the pieces.
    var reduceMotion = false

    private lazy var camera = PerspectiveCamera()
    private var isSetUp = false
    private var lightRig: KitchenLighting.Rig?
    /// The camera yaw (degrees) the lights and the tiles were last turned for.
    private var lightsYaw: Double = 0
    private var tilesYaw: Double = 0
    private var input: BoardSceneInput?
    private var viewport = BoardViewport(width: 375, height: 667)
    private var overviewPose = BoardCamera.overview(in: BoardViewport(width: 375, height: 667))
    private var time: Double = 0

    // Camera. The automatic shot is worked out when what it frames changes (`refreshShot`), never per frame;
    // a change of shot glides there (`BoardCameraGlide`) and a stiff spring smooths what is shown.
    private var spring = BoardCameraSpring()
    /// (A cheap placeholder until the first input: SwiftUI may build throwaway instances of this class.)
    private var shotPose = BoardCameraPose(target: .zero, distance: 200, elevation: BoardCamera.overviewElevation)
    private var shotKey: ShotKey?
    /// A long move's push-in shots (one per space reached), empty when the move fits one still shot.
    private var panWindows: [BoardCameraPose] = []
    private var shownCues: [BoardCue] = []
    private var shownPathCues: [BoardPathCue] = []
    /// The turn's yaw, chosen at its roll (or fork) and kept for its move and landing.
    private var turnYaw: Double = 0
    private var turnYawFor: PlayerID?
    /// The yaw the turn's move ended on, for its landing (nil until it has moved).
    private var landingYaw: Double?
    /// Spaces past the roll shot that get a cue when off screen (where the road goes on).
    private var cueSpaces: [Int] = []
    private var glide: BoardCameraGlide?
    private var wantsGlide = false
    /// The automatic shot (zoom applied) before the player's slide: what a drag moves from.
    private var baseGoal: BoardCameraPose?
    private var lastZoom: Double = 0
    private var lastPan: SIMD2<Double>?

    /// Everything the automatic shot depends on.
    private struct ShotKey: Equatable {
        var phase: PartyBoard.Phase
        var turn: PlayerID?
        var moverSpace: Int?
        var sharing: Int
        var path: [Int]
        var pathSeq: Int
        var forkFrom: Int?
        var forkOptions: [Int]?
        /// Everyone else, per space (their heads stay clear of the HUD where the shot frames them).
        var occupied: [Int: Int]
        var viewport: BoardViewport
    }

    // What has been animated already.
    private var handledPathSeq = -1
    private var handledRollSeq = -1
    private var handledNoteSeq = -1
    private var zoomTurn: PlayerID?

    private var pieces: [PlayerID: PieceRig] = [:]
    /// A piece is waiting for its person, or someone's look changed (`dressPieces`).
    private var needsDressing = false
    private var tiles: [Int: Entity] = [:]
    private lazy var dieRoot = Entity()
    private var dieFaces: [Entity] = []
    private var tumbleStart: Double?
    private var diePosition: SIMD3<Float>?
    private lazy var turnRing = Entity()
    private lazy var mePointer = ModelEntity()
    private lazy var badgeAnchor = Entity()
    private var badgeFor: PlayerID?
    private var badgeCache: [PlayerID: ModelEntity] = [:]
    private var optionRings: [Entity] = []
    private var optionLabels: [Entity] = []
    private var labelCache: [String: ModelEntity] = [:]
    private var shownOptions: [Int] = []
    private lazy var pulse = ModelEntity()
    private var pulseStart: Double?
    private var pulseMaterials: [PartyBoard.Tone: any RealityKit.Material] = [:]
    private var crumbs: [Crumb] = []
    private var burstStart: Double?

    static let pulseLife: Double = 0.7
    static let burstLife: Double = 1.6
    /// Crumbs in a good-news pop: 14 on high phones, fewer on lower tiers.
    static var crumbCount: Int { GraphicsSettings.profile.particles(14) }
    /// The die's middle floats this far above a figurine's head (half its diagonal plus 1 cm, so its corners
    /// clear the head as it tumbles), and its size (the kit's die is 1.6 units across: 2.9 cm).
    static let dieLift = Float(BoardShot.dieLift)
    static let dieUnit = Float(BoardShot.dieSize / 1.6)

    private struct PieceRig {
        let root: Entity
        /// The piece: stand and person (turned to face its hop, stretched, leaned and squashed: `PieceBounce`).
        let figure: Entity
        let shadow: Entity
        /// Who the piece is: the look its person was built from (nil until dressed, `dressPieces`), its person
        /// entity and its joints, and whether it is in its leap pose.
        var person: AvatarLook?
        var personEntity: Entity?
        var rig: ToyFigureRig?
        var leaping = false
        var position: SIMD3<Double>
        var plan: HopPlan?
        var landedHops = 0
        var squashStart: Double?
        var squashDepth = PieceBounce.landDepth
        /// Facing (radians about +Y), eased so a turn at a corner or back to the camera is not a snap.
        var yaw = BoardLayout3D.restYaw
        /// The tile height the piece last stood on (its shadow stays on the board while it is in the air).
        var ground: Double
        /// Height the contact shadow was last settled for (skip the update while it rests).
        var shadowHeight: Float = -1
    }

    private struct Crumb {
        let entity: ModelEntity
        var position: SIMD3<Float> = .zero
        var velocity: SIMD3<Float> = .zero
        var angle: Float = 0
        var spin: Float = 0
    }

    init() {}

    deinit { subscription?.cancel() }

    // MARK: Building

    func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        camera.camera.near = 2
        camera.camera.far = 5000
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = Float(BoardCamera.fov)
        root.addChild(camera)

        // Lights first: the rig tunes ceramic roughness for materials built after it. The span covers the
        // whole-board shot (the camera stands up to about 300 cm off), so the far pieces keep their shadows.
        // The camera turns all the way round the table, so the key and fill are re-aimed as it turns (`aimLights`).
        lightRig = KitchenLighting.install(on: root, unit: 1, focus: .zero, span: 230, cameraYaw: 0)
        root.addChild(KitchenProps.skyDome(radius: 2400))
        // The kitchen: a butcher-block worktop under the mat and four walls (the camera turns all the way round)
        // with the window, cabinets and the everyday things on the counter, far enough out that the camera's eye
        // always stands inside them (`BoardLayout3D.roomWallGap`). Real scale (1 cm = 1 unit).
        root.addChild(KitchenRoom.build(around: [Float(BoardLayout3D.roomHalf.x), Float(BoardLayout3D.roomHalf.z)], unit: 1,
                                        enclosure: .all, counter: .butcherBlock, wallGap: Float(BoardLayout3D.roomWallGap),
                                        seed: 3))
        root.addChild(Self.makeMat())
        root.addChild(Self.makePaths())
        root.addChild(Self.makeProps())
        for space in Board.spaces {
            let tile = Self.makeTile(space)
            tiles[space.id] = tile
            root.addChild(tile)
        }

        // The die: one prebuilt die per face, only one shown.
        for face in 1...6 {
            let d = KitchenProps.die(face: face, unit: Self.dieUnit)
            // Centred on the root (the kit builds it round its middle), so it tumbles about its own middle and never
            // swings down onto the head under it.
            d.position = .zero
            d.isEnabled = face == 1
            dieFaces.append(d)
            dieRoot.addChild(d)
        }
        dieRoot.isEnabled = false
        root.addChild(dieRoot)

        // Whose turn: a butter ring on the board round their piece.
        if let mesh = KitchenMeshes.ring(radius: 3.6, width: 0.7, segments: 40) {
            let ring = ModelEntity(mesh: mesh, materials: [KitchenMaterial.unlit(DesignTokens.Accent.butter.light)])
            ring.components.set(DynamicLightShadowComponent(castsShadow: false))
            turnRing.addChild(ring)
        }
        turnRing.isEnabled = false
        root.addChild(turnRing)

        // My piece: a small dark pointer over its head.
        mePointer = ModelEntity(mesh: .generateCone(height: 1.8, radius: 1.0),
                                materials: [KitchenMaterial.unlit(KitchenPalette.rubber)])
        mePointer.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
        mePointer.components.set(DynamicLightShadowComponent(castsShadow: false))
        mePointer.isEnabled = false
        root.addChild(mePointer)

        badgeAnchor.isEnabled = false
        root.addChild(badgeAnchor)

        // Fork options: a terracotta ring round each option tile and its name floating over it.
        for _ in 0..<2 {
            let ring = Entity()
            if let mesh = KitchenMeshes.ring(radius: Float(BoardLayout3D.tileRadius * 1.45), width: 0.8, segments: 40) {
                let m = ModelEntity(mesh: mesh, materials: [KitchenMaterial.unlit(DesignTokens.Accent.terracotta.light)])
                m.components.set(DynamicLightShadowComponent(castsShadow: false))
                ring.addChild(m)
            }
            ring.isEnabled = false
            root.addChild(ring)
            optionRings.append(ring)
            let label = Entity()
            label.isEnabled = false
            root.addChild(label)
            optionLabels.append(label)
        }

        // Landing pulse (one flat ring, reused) and a pool of crumbs for good news.
        if let mesh = KitchenMeshes.ring(radius: Float(BoardLayout3D.tileRadius * 1.3), width: 0.9, segments: 40) {
            pulse = ModelEntity(mesh: mesh, materials: [KitchenMaterial.unlit(DesignTokens.Accent.sage.light)])
        }
        pulse.components.set(DynamicLightShadowComponent(castsShadow: false))
        pulse.components.set(OpacityComponent(opacity: 0))
        pulse.isEnabled = false
        root.addChild(pulse)
        let crumbColours = [KitchenPalette.crust, KitchenPalette.cookie, KitchenPalette.butter, KitchenPalette.chalk]
        let crumbMesh = MeshResource.generateBox(size: 0.7, cornerRadius: 0.2)
        for k in 0..<Self.crumbCount {
            let e = ModelEntity(mesh: crumbMesh, materials: [KitchenMaterial.matteFood(crumbColours[k % crumbColours.count])])
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            e.isEnabled = false
            root.addChild(e)
            crumbs.append(Crumb(entity: e))
        }
        placeCamera(overviewPose)
    }

    // MARK: Inputs from SwiftUI

    func setViewport(_ v: BoardViewport) {
        guard v != viewport else { return }
        viewport = v
        overviewPose = BoardCamera.overview(in: v)
        refreshShot()
    }

    /// Works out the automatic shot again if anything it frames has changed (phase, turn, path, fork, HUD), and
    /// asks for a glide to it.
    private func refreshShot() {
        guard let input else { return }
        let moverSpace = input.turn.flatMap { id in input.seats.first { $0.id == id }?.space }
        let sharing = moverSpace.map { space in input.seats.filter { $0.space == space }.count } ?? 1
        var occupied: [Int: Int] = [:]
        for seat in input.seats where seat.id != input.turn { occupied[seat.space, default: 0] += 1 }
        let key = ShotKey(phase: input.phase, turn: input.turn, moverSpace: moverSpace, sharing: sharing, path: input.path,
                          pathSeq: input.pathSeq, forkFrom: input.forkFrom, forkOptions: input.forkOptions,
                          occupied: occupied, viewport: viewport)
        guard key != shotKey else { return }
        shotKey = key
        panWindows = []
        cueSpaces = []
        wantsGlide = true
        if turnYawFor != input.turn { landingYaw = nil }
        // The turn's yaw: kept from its roll or fork; worked out from where the move starts if we missed those.
        func yaw(from space: Int) -> Double {
            if turnYawFor == input.turn, input.turn != nil { return turnYaw }
            let y = BoardCameraDirector.rollShot(mover: space, overview: overviewPose, in: viewport).pose.yaw
            turnYaw = y
            turnYawFor = input.turn
            return y
        }
        switch input.phase {
        case .roll where moverSpace != nil:
            let mover = moverSpace ?? 0
            let shot = BoardCameraDirector.rollShot(mover: mover, sharing: sharing, occupied: occupied, overview: overviewPose,
                                                    in: viewport)
            shotPose = shot.pose
            turnYaw = shot.pose.yaw
            turnYawFor = input.turn
            landingYaw = nil
            cueSpaces = BoardCameraDirector.aheadCueSpaces(from: mover, ahead: shot.ahead)
        case .fork where moverSpace != nil:
            let from = input.forkFrom ?? moverSpace ?? 0
            let shot = BoardCameraDirector.forkShot(from: from, options: input.forkOptions ?? [], overview: overviewPose,
                                                    in: viewport)
            shotPose = shot.pose
            turnYaw = shot.pose.yaw
            turnYawFor = input.turn
            landingYaw = nil
        case .moving where input.path.count > 1:
            // Followed space by space from the turn's yaw (worked out again from the same yaw if the HUD changes
            // mid-move, so the follow carries on where it was); the landing keeps the yaw the follow ends on.
            let y = yaw(from: input.path[0])
            panWindows = BoardCameraDirector.moveWindows(path: input.path, yaw: y, occupied: occupied, overview: overviewPose,
                                                         in: viewport)
            shotPose = panWindows.first ?? overviewPose
            landingYaw = panWindows.last?.yaw
        default:
            let y = moverSpace.map { landingYaw ?? yaw(from: input.path.first ?? $0) }
            shotPose = BoardCameraDirector.shot(phase: input.phase, moverSpace: moverSpace, path: input.path,
                                                forkFrom: input.forkFrom, forkOptions: input.forkOptions, yaw: y,
                                                sharing: sharing, overview: overviewPose, in: viewport)
        }
    }

    /// The player slid the table: `start` (where the slide began) plus a drag of `translation` points.
    func drag(from start: SIMD2<Double>, translation: SIMD2<Double>) {
        guard let base = baseGoal else { return }
        control.pan = BoardCameraDirector.dragged(from: start, translation: translation, pose: base, in: viewport)
    }

    func apply(_ new: BoardSceneInput) {
        let old = input
        input = new
        if old?.players != new.players {
            badgeCache.removeAll()
            badgeFor = nil
            needsDressing = true
        }
        // Pieces: create each seat's once; hide anyone who left.
        for seat in new.seats where pieces[seat.id] == nil {
            pieces[seat.id] = makePiece(seat.id, players: new.players)
        }
        let seated = Set(new.seats.map(\.id))
        for (id, rig) in pieces { Self.setEnabled(rig.root, seated.contains(id)) }

        if old == nil {
            // First sight (or the board coming back): stand everyone where they are, replay nothing.
            handledPathSeq = new.pathSeq
            handledRollSeq = new.rollSeq
            handledNoteSeq = new.noteSeq ?? -1
            tumbleStart = nil
            diePosition = nil
            pulseStart = nil
            Self.setEnabled(pulse, false)
            burstStart = nil
            for c in crumbs { Self.setEnabled(c.entity, false) }
            // Clear every plan first, so the seats below are worked out with nobody in the air.
            for id in Array(pieces.keys) { pieces[id]?.plan = nil; pieces[id]?.squashStart = nil }
            for seat in new.seats {
                guard var rig = pieces[seat.id] else { continue }
                rig.position = restPosition(seat.id, in: new)
                rig.ground = rig.position.y
                pieces[seat.id] = rig
            }
            zoomTurn = new.turn
            #if DEBUG
            // For screenshots: `-LGDebugWholeBoard` opens the board on the whole-board shot (until the turn passes).
            if ProcessInfo.processInfo.arguments.contains("-LGDebugWholeBoard") { control.zoomOverride = 1 }
            #endif
            shotKey = nil
            refreshShot()
            // Snap to the shot on the next frame (the board just appeared; nothing to glide from).
            spring.reset(to: nil)
            return
        }

        if new.turn != zoomTurn {
            // A new turn: back to the composed shot.
            zoomTurn = new.turn
            control.follow()
        } else if new.phase != old?.phase, new.turn == new.me, new.phase == .roll || new.phase == .fork {
            // My own decision needs the composed shot.
            control.follow()
        }

        // A fresh roll: the die tumbles before the piece sets off.
        let freshRoll = new.rollSeq != handledRollSeq && new.phase == .moving
        if new.rollSeq != handledRollSeq {
            handledRollSeq = new.rollSeq
            if freshRoll { tumbleStart = time }
        }
        // A new path for the mover: hop it space by space.
        if new.pathSeq != handledPathSeq {
            handledPathSeq = new.pathSeq
            if let mover = new.turn, new.path.count > 1, var rig = pieces[mover] {
                var start = time + (freshRoll ? PartyBoard.rollShow : 0)
                var points = new.path.map { BoardLayout3D.position(of: $0) }
                if let running = rig.plan, let last = running.points.last {
                    // Still finishing the last segment: carry on from where it ends.
                    points[0] = last
                    start = max(start, running.end)
                } else {
                    points[0] = rig.position
                }
                rig.plan = HopPlan(points: points, start: start, durations: BoardLayout3D.hopDurations(path: new.path))
                rig.landedHops = 0
                pieces[mover] = rig
            }
        }
        refreshShot()
        // Something happened on the space: a pulse in its tone and, for good news, a pop of crumbs.
        if let seq = new.noteSeq, seq != handledNoteSeq {
            handledNoteSeq = seq
            if new.phase == .event, let mover = new.turn, let space = new.seats.first(where: { $0.id == mover })?.space {
                startPulse(at: space, tone: new.noteTone ?? .neutral)
            }
        }
    }

    /// A board view appeared: it owns the board from now on, even before its RealityView has been made, so a late
    /// `onDisappear` from the previous view can't detach it.
    func claim(_ id: UUID) {
        owner = id
    }

    /// A new board view's RealityView was made: `root` moves onto its `anchor` (already in that view's content) and
    /// `id` owns the board from now on.
    func mount(on anchor: Entity, owner id: UUID) {
        owner = id
        self.anchor = anchor
        remount()
    }

    /// Puts `root` back on the owner's anchor if anything took it off. Cheap; run every frame.
    func remount() {
        guard let anchor, root.parent !== anchor else { return }
        anchor.addChild(root)
    }

    /// The board screen went away (a minigame, a bake-off): the next input is treated as a fresh look, so moves
    /// made meanwhile are not replayed when the board comes back. Only the view that owns the board detaches it:
    /// an old view that SwiftUI clears away late, after the board has already come back on a new one, does nothing.
    func detach(owner id: UUID) {
        guard owner == id else { return }
        owner = nil
        anchor = nil
        subscription?.cancel()
        subscription = nil
        input = nil
        shownCues = []
        shownPathCues = []
        glide = nil
        if !control.cues.isEmpty { control.cues = [] }
        if !control.pathCues.isEmpty { control.pathCues = [] }
    }

    // MARK: Per frame

    func update(delta: Double) {
        guard isSetUp else { return }
        #if DEBUG
        if let anchor, root.parent !== anchor { print("Board3DScene: the board was off its anchor; putting it back") }
        #endif
        remount()
        let dt = min(max(delta, 0), 0.1)
        time += dt
        guard let input else { return }
        if needsDressing { dressPieces(input) }

        // Who stands where (pieces in the air don't count), so pieces sharing a space spread round it. At rest
        // they face the camera as it turns.
        let faceCamera = BoardLayout3D.restYaw(cameraYaw: spring.pose?.yaw ?? shotPose.yaw)
        for seat in input.seats {
            guard var rig = pieces[seat.id] else { continue }
            var wantedYaw = faceCamera
            var flight: Double?
            if let plan = rig.plan {
                let s = plan.sample(at: time)
                if s.landed > rig.landedHops {
                    rig.landedHops = s.landed
                    rig.squashStart = time
                    // The last landing sets the piece down; the ones on the way are lighter (it goes on).
                    rig.squashDepth = s.done ? PieceBounce.landDepth : PieceBounce.passDepth
                    rig.ground = plan.points[min(s.landed, plan.points.count - 1)].y
                }
                rig.position = s.position
                if !s.done && time >= plan.start {
                    flight = s.progress
                    wantedYaw = s.yaw
                }
                if s.done { rig.plan = nil }
            } else {
                let target = restPosition(seat.id, in: input)
                let gap = target - rig.position
                if (gap.x * gap.x + gap.z * gap.z) > 25 {
                    // Moved without a path (a Lazy Susan swap, a rejoin): one hop across.
                    rig.plan = HopPlan(points: [rig.position, target], start: time)
                    rig.landedHops = 0
                } else {
                    rig.position += gap * (1 - exp(-12 * dt))
                    rig.ground = target.y
                }
            }
            // Facing: quick in the air (a corner turn between hops), gentler back toward the camera on landing.
            var turn = wantedYaw - rig.yaw
            turn = atan2(sin(turn), cos(turn))
            rig.yaw += turn * (1 - exp(-(flight == nil ? 9 : 22) * dt))

            // Weight: stretch and lean in the air, squash on landing (`PieceBounce`), none under Reduce Motion.
            var height: Double = 1
            var lean: Double = 0
            if let start = rig.squashStart {
                let age = time - start
                if age >= PieceBounce.settleTime || reduceMotion {
                    rig.squashStart = nil
                } else {
                    height *= PieceBounce.squash(since: age, depth: rig.squashDepth)
                }
            }
            if let u = flight, !reduceMotion {
                height *= PieceBounce.stretch(progress: u)
                lean = PieceBounce.lean(progress: u)
            }
            // In the air the person leaps (mid-stride, arms swinging); landed, they stand looking up at the player.
            // Only on the change.
            let leaping = flight != nil
            if leaping != rig.leaping, let joints = rig.rig {
                joints.apply(leaping ? BoardPiece3D.airPose : BoardPiece3D.restPose)
                rig.leaping = leaping
            }
            let width = Float(PieceBounce.width(forHeight: height))
            rig.figure.scale = [width, Float(height), width]
            // The figure faces +X: leaning forward tips its top toward +X, a turn about -Z.
            rig.figure.orientation = simd_quatf(angle: Float(rig.yaw), axis: [0, 1, 0])
                * simd_quatf(angle: Float(-lean), axis: [0, 0, 1])
            rig.root.position = Self.float(rig.position)

            // The contact shadow stays on the tile, shrinking and fading as the piece rises.
            let lift = Float(max(0, rig.position.y - rig.ground))
            if abs(lift - rig.shadowHeight) > 0.01 {
                rig.shadowHeight = lift
                rig.shadow.position = [0, -lift + 0.04, 0]
                KitchenProps.settleContactShadow(rig.shadow, height: lift, unit: 1)
            }
            pieces[seat.id] = rig
        }

        updateDie(input, dt: dt)
        updateMarkers(input)
        updateOptions(input)
        updatePulse(dt: dt)
        updateCamera(input, dt: dt)
    }

    private func restPosition(_ id: PlayerID, in input: BoardSceneInput) -> SIMD3<Double> {
        guard let seat = input.seats.first(where: { $0.id == id }) else { return BoardLayout3D.centre }
        // Pieces still on their way here don't take a place yet; the others make room once they land. (A piece
        // only hopping round its own tile to a new place keeps one, so a shuffle settles in one go.) The player
        // whose turn it is takes the place nearest the camera (slot 0), the rest go round in seat order.
        let tile = BoardLayout3D.position(of: seat.space)
        func placed(_ other: PlayerID) -> Bool {
            guard other != id, let plan = pieces[other]?.plan, let from = plan.points.first else { return true }
            let d = from - tile
            return (d.x * d.x + d.z * d.z).squareRoot() <= BoardShot.crowdRadius + 1
        }
        var here = input.seats.filter { $0.space == seat.space && placed($0.id) }
        if let turn = input.turn, let k = here.firstIndex(where: { $0.id == turn }) { here.insert(here.remove(at: k), at: 0) }
        let slot = here.firstIndex { $0.id == id } ?? 0
        return BoardLayout3D.piecePosition(space: seat.space, slot: slot, of: here.count, cameraYaw: shotPose.yaw)
    }

    /// The die tumbles over the mover's head while the roll shows (the piece stands still then), its middle
    /// `dieLift` over the head and bouncing at most 1.5 cm higher, so it never touches the head or floats in
    /// front of the pieces mid-move. Then it goes: the status row shows the number for the rest of the move.
    private func updateDie(_ input: BoardSceneInput, dt: Double) {
        guard input.phase == .moving, let start = tumbleStart, time - start < PartyBoard.rollShow,
              let mover = input.turn, let rig = pieces[mover], let face = input.die else {
            if let start = tumbleStart, time - start >= PartyBoard.rollShow || input.phase != .moving { tumbleStart = nil }
            Self.setEnabled(dieRoot, false)
            diePosition = nil
            return
        }
        let head = Self.float(rig.position) + [0, Float(BoardLayout3D.figureHeight) + Self.dieLift, 0]
        var p = diePosition ?? head
        p += (head - p) * Float(1 - exp(-10 * dt))
        diePosition = p
        let t = time - start
        // The faces flicker while it turns and it settles on the roll for the last fifth.
        let settled = t > PartyBoard.rollShow * 0.8
        let shown = settled ? face : (Int(t / 0.08) * 5 + face) % 6 + 1
        let bounce = settled ? 0 : Float(abs(sin(t * 11))) * 1.5
        dieRoot.orientation = settled ? simd_quatf(angle: 0.35, axis: [0, 1, 0])
            : simd_quatf(angle: Float(t * 13), axis: simd_normalize(SIMD3<Float>(1, 0.6, 0.3)))
        for (k, d) in dieFaces.enumerated() { Self.setEnabled(d, k + 1 == shown) }
        dieRoot.position = p + [0, bounce, 0]
        Self.setEnabled(dieRoot, true)
    }

    private func updateMarkers(_ input: BoardSceneInput) {
        if let turn = input.turn, let rig = pieces[turn], rig.root.isEnabled {
            turnRing.position = [Float(rig.position.x), Float(rig.ground) + 0.06, Float(rig.position.z)]
            Self.setEnabled(turnRing, true)
        } else {
            Self.setEnabled(turnRing, false)
        }
        // (Hidden while the die floats over my own piece: the die is in its place.)
        let dieOverMe = dieRoot.isEnabled && input.turn == input.me
        if let rig = pieces[input.me], rig.root.isEnabled, !dieOverMe {
            mePointer.position = Self.float(rig.position) + [0, Float(BoardLayout3D.figureHeight) + 1.6, 0]
            Self.setEnabled(mePointer, true)
        } else {
            Self.setEnabled(mePointer, false)
        }
        // The roller's name card while they decide, on the table in front of their feet (it covers nobody: they
        // stand at the front of anyone sharing the space). Not this far out on the whole board, where it is too
        // small to read and the status row says whose turn it is.
        let badgeWanted: PlayerID? = input.phase == .roll && (control.zoomOverride ?? 0) < 0.5 ? input.turn : nil
        if badgeWanted != badgeFor {
            for child in Array(badgeAnchor.children) { child.removeFromParent() }
            if let id = badgeWanted, let card = badgeCard(id, players: input.players) {
                badgeAnchor.addChild(card.clone(recursive: true))
            }
            badgeFor = badgeWanted
        }
        if let id = badgeFor, let rig = pieces[id], !badgeAnchor.children.isEmpty {
            let foot = SIMD3(rig.position.x, rig.ground, rig.position.z)
            badgeAnchor.position = Self.float(BoardShot.nameplateCentre(foot: foot, yaw: spring.pose?.yaw ?? shotPose.yaw))
            Self.setEnabled(badgeAnchor, true)
        } else {
            Self.setEnabled(badgeAnchor, false)
        }
    }

    private func updateOptions(_ input: BoardSceneInput) {
        let options = Array((input.forkOptions ?? []).prefix(optionRings.count))
        if options != shownOptions {
            shownOptions = options
            for (k, label) in optionLabels.enumerated() {
                for child in Array(label.children) { child.removeFromParent() }
                if k < options.count, let from = input.forkFrom,
                   let card = labelCard(Board.optionTitle(from: from, to: options[k])) {
                    label.addChild(card.clone(recursive: true))
                }
            }
        }
        for k in 0..<optionRings.count {
            if k < options.count {
                let p = Self.float(BoardLayout3D.position(of: options[k]))
                optionRings[k].position = [p.x, Float(BoardLayout3D.matTop) + 0.08, p.z]
                optionLabels[k].position = p + [0, 6.5, 0]
                Self.setEnabled(optionRings[k], true)
                Self.setEnabled(optionLabels[k], !optionLabels[k].children.isEmpty)
            } else {
                Self.setEnabled(optionRings[k], false)
                Self.setEnabled(optionLabels[k], false)
            }
        }
    }

    private func updateCamera(_ input: BoardSceneInput, dt: Double) {
        var goal = shotPose
        var omega = BoardCameraSpring.omega
        if !panWindows.isEmpty, input.phase == .moving {
            // A long move: pan along with the piece, from window to window, eased by its own hop clock (no lag
            // to build up), with a stiff spring only to smooth the hand-over from the shot before.
            if let turn = input.turn, let plan = pieces[turn]?.plan {
                if time >= plan.start {
                    let s = plan.sample(at: time)
                    goal = BoardCameraDirector.panned(panWindows, landed: s.landed, progress: s.progress) ?? goal
                    omega = 30
                }
            } else if let last = panWindows.last {
                goal = last
            }
        }
        if let z = control.zoomOverride {
            goal = BoardCameraDirector.pose(zoom: z, shot: goal, overview: overviewPose)
        }
        baseGoal = goal
        if let pan = control.pan {
            goal = BoardCameraDirector.pose(goal, panned: pan)
        }
        // A jump (a new shot, the whole-board button, the slide let go of) glides; a pinch or a drag follows the
        // fingers through the spring alone.
        let zoom = control.zoomOverride ?? 0
        if abs(zoom - lastZoom) > 0.3 || (lastPan != nil && control.pan == nil) { wantsGlide = true }
        lastZoom = zoom
        lastPan = control.pan
        if wantsGlide {
            wantsGlide = false
            if let shown = spring.pose {
                var subject: [SIMD3<Double>] = []
                if let turn = input.turn, let rig = pieces[turn], control.zoomOverride == nil, control.pan == nil {
                    subject = BoardShot.column(SIMD3(rig.position.x, rig.ground, rig.position.z),
                                               radius: BoardLayout3D.figureBaseRadius, height: BoardLayout3D.figureHeight)
                }
                glide = BoardCameraGlide.make(from: shown, to: goal, subject: subject, start: time, in: viewport)
            }
        }
        if let g = glide {
            if time >= g.end {
                glide = nil
            } else {
                goal = g.pose(at: time, toward: goal)
            }
        }
        let pose = spring.step(toward: goal, dt: dt, omega: omega)
        placeCamera(pose)
        updateCues(input, pose: pose)
    }

    /// A cue on the edge of the free area for every piece the camera does not show (off screen or under the HUD).
    /// Rounded (`BoardEdgeCue.quantised`) and only handed to SwiftUI when it changes.
    private func updateCues(_ input: BoardSceneInput, pose: BoardCameraPose) {
        var cues: [BoardCue] = []
        for seat in input.seats {
            guard let rig = pieces[seat.id], rig.root.isEnabled else { continue }
            let middle = rig.position + SIMD3(0, BoardLayout3D.figureHeight / 2, 0)
            if let cue = viewport.edgeCue(for: pose.project(middle, in: viewport), inset: Self.cueInset) {
                cues.append(BoardCue(id: seat.id, cue: cue.quantised()))
            }
        }
        if cues != shownCues {
            shownCues = cues
            control.cues = cues
        }
        // Where the road goes on past a roll shot that could not hold a full die roll.
        var pathCues: [BoardPathCue] = []
        if input.phase == .roll, !control.isLookingAround {
            for id in cueSpaces {
                if let cue = viewport.edgeCue(for: pose.project(BoardLayout3D.position(of: id), in: viewport), inset: Self.cueInset) {
                    pathCues.append(BoardPathCue(id: id, cue: cue.quantised()))
                }
            }
        }
        if pathCues != shownPathCues {
            shownPathCues = pathCues
            control.pathCues = pathCues
        }
    }

    /// Half a cue's size plus a little air (points).
    static let cueInset: Double = 26

    private func placeCamera(_ pose: BoardCameraPose) {
        camera.look(at: Self.float(pose.target), from: Self.float(pose.eye), relativeTo: nil)
        turnWithCamera(yaw: pose.yaw)
    }

    /// Keeps the board reading the right way up as the camera turns round the table: each tile turns with it
    /// (its symbol stays upright on screen and its point or flat side stays away from the viewer, as built for
    /// yaw 0), and the key and fill lights keep their places relative to the camera, so shadows still fall right
    /// and away. Only when the yaw has moved a degree (tiles) or three (lights): nothing while the camera is still.
    private func turnWithCamera(yaw: Double) {
        if abs(BoardCamera.turn(from: tilesYaw, to: yaw)) > 1 {
            tilesYaw = yaw
            let turn = simd_quatf(angle: Float(yaw * Double.pi / 180), axis: [0, 1, 0])
            for tile in tiles.values { tile.orientation = turn }
        }
        if abs(BoardCamera.turn(from: lightsYaw, to: yaw)) > 3 {
            lightsYaw = yaw
            lightRig?.aim(cameraYaw: Float(yaw * Double.pi / 180))
        }
    }

    // MARK: Effects

    private func startPulse(at space: Int, tone: PartyBoard.Tone) {
        let p = Self.float(BoardLayout3D.position(of: space))
        pulse.position = [p.x, Float(BoardLayout3D.matTop) + 0.1, p.z]
        pulse.model?.materials = [pulseMaterial(tone)]
        pulseStart = time
        Self.setEnabled(pulse, true)
        guard tone == .good || tone == .spoon else { return }
        burstStart = time
        var seed = UInt32(truncatingIfNeeded: space &* 2654435761 &+ handledNoteSeq)
        func rand() -> Float {
            seed = seed &* 1664525 &+ 1013904223
            return Float(seed >> 8) / Float(1 << 24)
        }
        for i in crumbs.indices {
            let a = rand() * 2 * .pi
            let speed = 9 + rand() * 9
            crumbs[i].position = p + [0, 1.5, 0]
            crumbs[i].velocity = [cos(a) * speed * 0.45, 22 + rand() * 12, sin(a) * speed * 0.45]
            crumbs[i].spin = (rand() - 0.5) * 14
            crumbs[i].angle = rand() * 6
            crumbs[i].entity.scale = .one
            Self.setEnabled(crumbs[i].entity, true)
        }
    }

    private func pulseMaterial(_ tone: PartyBoard.Tone) -> any RealityKit.Material {
        if let hit = pulseMaterials[tone] { return hit }
        let colour: HexColor
        switch tone {
        case .good: colour = DesignTokens.Accent.sage.light
        case .bad: colour = DesignTokens.Accent.tomato.light
        case .neutral: colour = DesignTokens.Accent.duckEgg.light
        case .spoon: colour = DesignTokens.Accent.butter.light
        }
        let m = KitchenMaterial.unlit(colour)
        pulseMaterials[tone] = m
        return m
    }

    private func updatePulse(dt: Double) {
        if let start = pulseStart {
            let t = (time - start) / Self.pulseLife
            if t >= 1 {
                pulseStart = nil
                Self.setEnabled(pulse, false)
            } else {
                let s = Float(1 + t * 1.4)
                pulse.scale = [s, 1, s]
                pulse.components.set(OpacityComponent(opacity: Float(1 - t)))
            }
        }
        guard let start = burstStart else { return }
        let age = time - start
        if age >= Self.burstLife {
            burstStart = nil
            for c in crumbs { Self.setEnabled(c.entity, false) }
            return
        }
        let fdt = Float(dt)
        let fade = Float(min(1, (Self.burstLife - age) / 0.4))
        for i in crumbs.indices {
            var c = crumbs[i]
            let floor = Float(BoardLayout3D.matTop) + 0.4
            if c.position.y > floor || c.velocity.y > 0 {
                c.velocity.y -= 90 * fdt
                c.position += c.velocity * fdt
                c.angle += c.spin * fdt
                if c.position.y < floor {
                    c.position.y = floor
                    c.velocity = .zero
                }
            }
            c.entity.position = c.position
            c.entity.orientation = simd_quatf(angle: c.angle, axis: simd_normalize(SIMD3<Float>(0.3, 1, 0.5)))
            if fade < 1 { c.entity.scale = SIMD3(repeating: max(fade, 0.01)) }
            crumbs[i] = c
        }
    }

    // MARK: Taps

    /// The space id of a tapped entity (a tile or anything on it), if it is a fork option right now.
    func handleTap(on entity: Entity) {
        var e: Entity? = entity
        while let current = e {
            if current.name.hasPrefix("space-"), let id = Int(current.name.dropFirst(6)) {
                if shownOptions.contains(id) { onTapSpace?(id) }
                return
            }
            e = current.parent
        }
    }

    // MARK: Pieces

    private func makePiece(_ id: PlayerID, players: [PlayerInfo]) -> PieceRig {
        let player = partyPlayer(id, in: players)
        let root = Entity()
        root.name = "piece"
        // The stand now; the person goes on it from the frame loop (`dressPieces`), once the board's view has
        // prewarmed the figures, so building a piece never waits on a figure's meshes.
        let figure = Entity()
        figure.name = "pieceFigure"
        figure.addChild(BoardPiece3D.stand(player))
        figure.orientation = simd_quatf(angle: Float(BoardLayout3D.restYaw), axis: [0, 1, 0])
        root.addChild(figure)
        needsDressing = true
        let shadow = KitchenProps.contactShadow(radius: Float(BoardLayout3D.figureBaseRadius) * 1.5)
        root.addChild(shadow)
        root.position = Self.float(BoardLayout3D.centre)
        self.root.addChild(root)
        return PieceRig(root: root, figure: figure, shadow: shadow, position: BoardLayout3D.centre, ground: BoardLayout3D.matTop)
    }

    /// Puts each player's person on their stand, and swaps it when their look changed (a player edited their
    /// character, or the seat changed hands). Runs from the frame loop, which starts once the view's prewarm
    /// (`ToyFigureLook.prewarm`, `BoardPiece3D.requests`) has built every figure, so this only clones.
    private func dressPieces(_ input: BoardSceneInput) {
        needsDressing = false
        for (id, piece) in pieces {
            let player = partyPlayer(id, in: input.players)
            let look = player.displayLook
            guard piece.person != look else { continue }
            var rig = piece
            rig.personEntity?.removeFromParent()
            let person = BoardPiece3D.person(player)
            rig.figure.addChild(person)
            rig.personEntity = person
            rig.rig = ToyFigureRig(person)
            rig.person = look
            rig.leaping = false
            pieces[id] = rig
        }
    }

    private func badgeCard(_ id: PlayerID, players: [PlayerInfo]) -> ModelEntity? {
        if let hit = badgeCache[id] { return hit }
        guard let card = KitchenProps.nameBadge(for: partyPlayer(id, in: players), height: 3.6) else { return nil }
        badgeCache[id] = card
        return card
    }

    /// A cream card with `text`, facing the camera (fork option names).
    private func labelCard(_ text: String) -> ModelEntity? {
        if let hit = labelCache[text] { return hit }
        let content = Text(text)
            .font(.system(size: 30, weight: .bold, design: .rounded))
            .foregroundStyle(DesignTokens.Ink.primary.light.color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .frame(width: 360, height: 72)
            .background(DesignTokens.Surface.card.light.color, in: .capsule)
            .overlay { Capsule().strokeBorder(DesignTokens.Accent.terracotta.light.color, lineWidth: 3) }
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage, let texture = KitchenTextures.texture(image) else { return nil }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        let h: Float = 3.2
        let card = ModelEntity(mesh: .generatePlane(width: h * 5, height: h), materials: [material])
        card.facesCamera()
        card.components.set(DynamicLightShadowComponent(castsShadow: false))
        labelCache[text] = card
        return card
    }

    // MARK: The table (static, built once)

    /// The linen placemat the board is printed on, with a terracotta border stripe.
    static func makeMat() -> Entity {
        let mat = Entity()
        mat.name = "placemat"
        let w = Float(BoardLayout3D.matHalf.x * 2), d = Float(BoardLayout3D.matHalf.z * 2), h = Float(BoardLayout3D.matTop)
        let slab = KitchenProps.model(.generateBox(width: w, height: h, depth: d, cornerRadius: min(h / 2, 0.3)),
                                      KitchenMaterial.linen(tint: KitchenPalette.linen, repeats: 6), name: "mat")
        slab.position = [0, h / 2, 0]
        mat.addChild(slab)
        let stripe = KitchenMaterial.matteFood(KitchenPalette.terracottaPot)
        let inset: Float = 1.6, band: Float = 0.8
        for (size, pos) in [(SIMD3<Float>(w - 2 * inset, 0.06, band), SIMD3<Float>(0, h, -d / 2 + inset)),
                            (SIMD3<Float>(w - 2 * inset, 0.06, band), SIMD3<Float>(0, h, d / 2 - inset)),
                            (SIMD3<Float>(band, 0.06, d - 2 * inset), SIMD3<Float>(-w / 2 + inset, h, 0)),
                            (SIMD3<Float>(band, 0.06, d - 2 * inset), SIMD3<Float>(w / 2 - inset, h, 0))] {
            let e = KitchenProps.model(.generateBox(size: size), stripe, name: "stripe")
            e.position = pos
            mat.addChild(e)
        }
        KitchenProps.castsShadows(mat, false)
        return mat
    }

    /// The paths between spaces: a cream ribbon round the loop, a steel plank (a table knife's blade) for the
    /// Cutlery Bridge and a dashed chalk line for the Sugar Bowl shortcut. The ribbon and the dashes are one mesh
    /// each, so the whole path costs three draw calls.
    static func makePaths() -> Entity {
        let paths = Entity()
        paths.name = "paths"
        let y = Float(BoardLayout3D.matTop) + 0.08
        var ribbon: [(SIMD2<Float>, SIMD2<Float>)] = []
        var dashes: [(SIMD2<Float>, SIMD2<Float>)] = []
        for c in BoardLayout3D.connections {
            // By the step itself, not its start: the forks' loop steps (6 to 7, 18 to 19) stay on the ribbon.
            let kind = BoardLayout3D.pathKind(from: c.from, to: c.to)
            if kind == .bridge { continue }
            let shortcut = kind == .shortcut
            let a = flat(BoardLayout3D.position(of: c.from)), b = flat(BoardLayout3D.position(of: c.to))
            let length = simd_length(b - a)
            guard length > 0.01 else { continue }
            if shortcut {
                let dash: Float = 1.4, gap: Float = 1.3
                var t: Float = Float(BoardLayout3D.tileRadius) + 0.6
                while t + dash < length - Float(BoardLayout3D.tileRadius) - 0.6 {
                    let u = (b - a) / length
                    dashes.append((a + u * t, a + u * (t + dash)))
                    t += dash + gap
                }
            } else {
                ribbon.append((a, b))
            }
        }
        paths.addChild(KitchenProps.model(strips(ribbon, width: 2.4, y: y), KitchenMaterial.stoneware(), name: "ribbon"))
        paths.addChild(KitchenProps.model(strips(dashes, width: 0.9, y: y + 0.01), KitchenMaterial.chalk(opacity: 0.95),
                                          name: "shortcut"))
        // The Cutlery Bridge: a broad steel blade from the fork to where it rejoins the loop.
        let a = flat(BoardLayout3D.position(of: Board.bridgeFork)), b = flat(BoardLayout3D.position(of: Board.bridgeExit))
        let dir = b - a
        let plank = KitchenProps.model(.generateBox(width: simd_length(dir), height: 0.3, depth: 4.6, cornerRadius: 0.15),
                                       KitchenMaterial.steelBrushed, name: "bridge")
        plank.position = [(a.x + b.x) / 2, Float(BoardLayout3D.matTop) + 0.15, (a.y + b.y) / 2]
        plank.orientation = simd_quatf(angle: atan2(-dir.y, dir.x), axis: [0, 1, 0])
        paths.addChild(plank)
        KitchenProps.castsShadows(paths, false)
        return paths
    }

    private static func flat(_ v: SIMD3<Double>) -> SIMD2<Float> { SIMD2(Float(v.x), Float(v.z)) }

    /// Flat, upward-facing rectangles `width` wide along each (from, to) segment at height `y`, in one mesh.
    static func strips(_ segments: [(SIMD2<Float>, SIMD2<Float>)], width: Float, y: Float) -> MeshResource? {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for (a, b) in segments {
            let d = b - a
            let length = simd_length(d)
            guard length > 1e-4 else { continue }
            let side = SIMD2<Float>(-d.y, d.x) / length * (width / 2)
            let base = UInt32(positions.count)
            for p in [a - side, a + side, b + side, b - side] {
                positions.append([p.x, y, p.y])
                normals.append([0, 1, 0])
            }
            uvs += [[0, 0], [1, 0], [1, 1], [0, 1]]
            // Wound so the face points up (+Y) whichever way the segment runs.
            let up = (positions[Int(base + 1)] - positions[Int(base)])
            let across = (positions[Int(base + 3)] - positions[Int(base)])
            if simd_cross(up, across).y > 0 {
                indices += [base, base + 1, base + 2, base, base + 2, base + 3]
            } else {
                indices += [base, base + 2, base + 1, base, base + 3, base + 2]
            }
        }
        guard !indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: "strips")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    /// One space: its tile in its shape and colour, the symbol on top, a soft shadow under it, and a hit box so a
    /// fork option can be tapped.
    static func makeTile(_ space: Space) -> Entity {
        let style = TileStyle.of(space)
        let root = Entity()
        root.name = "space-\(space.id)"
        let p = BoardLayout3D.position(of: space.id)
        root.position = [Float(p.x), Float(BoardLayout3D.matTop), Float(p.z)]
        let r = Float(style.radius), h = Float(style.height)
        let glaze = KitchenMaterial.ceramic(tint: style.colour)
        var inscribed: Float = 1
        switch style.shape {
        case .napkin:
            root.addChild(box([2 * r, h, 2 * r], corner: 0.5, glaze, at: h / 2))
            // A folded corner: a smaller square turned half a quarter, in linen.
            let fold = box([1.1 * r, 0.12, 1.1 * r], corner: 0.3, KitchenMaterial.matteFood(KitchenPalette.terracottaPot), at: h + 0.06)
            fold.position.x = -r * 0.55
            fold.position.z = r * 0.55
            fold.orientation = simd_quatf(angle: .pi / 4, axis: [0, 1, 0])
            fold.scale = [0.5, 1, 0.5]
            root.addChild(fold)
            inscribed = 0.85
        case .cube:
            root.addChild(box([1.6 * r, h, 1.6 * r], corner: 0.45, KitchenMaterial.enamel(tint: style.colour), at: h / 2))
            inscribed = 0.75
        case .square:
            root.addChild(box([1.8 * r, h, 1.8 * r], corner: 0.6, KitchenMaterial.steelBrushed, at: h / 2))
            inscribed = 0.85
        case .disc, .turntable:
            root.addChild(KitchenProps.model(prism(radius: r, height: h, sides: 36), glaze, name: "tile"))
            if style.shape == .turntable, let ring = KitchenMeshes.ring(radius: r * 0.86, width: 0.45, segments: 36) {
                let e = KitchenProps.model(ring, KitchenMaterial.wood(.dark), name: "turntable")
                e.position.y = h + 0.03
                root.addChild(e)
            }
            inscribed = style.shape == .turntable ? 0.7 : 0.9
        case .triangle, .diamond, .pentagon, .hexagon, .octagon:
            let n = style.shape.sides ?? 6
            let e = KitchenProps.model(prism(radius: r, height: h, sides: n), glaze, name: "tile")
            // A point (or, for even shapes, a flat side) away from the camera.
            switch n {
            case 3, 5: e.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
            case 8: e.orientation = simd_quatf(angle: .pi / 8, axis: [0, 1, 0])
            default: break
            }
            root.addChild(e)
            inscribed = Float(cos(Double.pi / Double(n)))
            if n == 3 {
                // The triangle's centroid sits a little toward its point; nudge the symbol into the wide part.
                inscribed = 0.62
            }
        }
        // The symbol, printed on top.
        if let texture = KitchenTextures.markDecal(symbol: style.symbol) {
            let size = 2 * r * inscribed * 0.95
            let decal = KitchenProps.model(.generatePlane(width: size, height: size),
                                           KitchenMaterial.unlitTexture(texture, tint: style.ink, key: style.symbol),
                                           name: "mark")
            decal.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            decal.position = [0, h + 0.05, style.shape == .triangle ? r * 0.12 : 0]
            root.addChild(decal)
        }
        let shadow = KitchenProps.contactShadow(radius: r * 1.45)
        shadow.position.y = 0.03
        root.addChild(shadow)
        root.components.set(CollisionComponent(shapes: [ShapeResource.generateBox(size: [2.4 * r, h + 7, 2.4 * r])
                .offsetBy(translation: [0, (h + 7) / 2, 0])]))
        root.components.set(InputTargetComponent())
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A tile body: a prism with `sides` sides (36 reads as round), a softly bevelled top edge, open underneath.
    static func prism(radius r: Float, height h: Float, sides: Int) -> MeshResource? {
        let b = min(0.25, h * 0.3)
        return KitchenMeshes.lathe(profile: [[r, 0], [r, h - b], [r - b * 0.4, h - b * 0.25], [r - b, h], [r - b, h], [0, h]],
                                   segments: sides)
    }

    private static func box(_ size: SIMD3<Float>, corner: Float, _ material: any RealityKit.Material, at y: Float) -> ModelEntity {
        let e = KitchenProps.model(.generateBox(width: size.x, height: size.y, depth: size.z,
                                                cornerRadius: min(corner, size.y / 2)), material, name: "tile")
        e.position.y = y
        return e
    }

    /// The set dressing: the toaster by its space, the sugar bowl and the tip jar by theirs, and crockery round the
    /// mat (none on the near side, so nothing stands between the camera and the board).
    static func makeProps() -> Entity {
        let props = Entity()
        props.name = "props"
        func add(_ e: Entity, _ x: Float, _ z: Float, yaw: Float = 0, y: Float = 0) {
            e.position = [x, y, z]
            if yaw != 0 { e.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
            props.addChild(e)
        }
        let mx = Float(BoardLayout3D.matHalf.x), mz = Float(BoardLayout3D.matHalf.z), top = Float(BoardLayout3D.matTop)

        // The toaster, just past the far edge by the toaster space.
        let toaster = Entity()
        toaster.addChild(box([13, 9, 7], corner: 2.2, KitchenMaterial.steelBrushed, at: 4.5))
        let slot = KitchenMaterial.unlit(KitchenPalette.rubber)
        for x in [-2.6, 2.6] as [Float] {
            let s = box([5.5, 0.2, 1.2], corner: 0.1, slot, at: 9.02)
            s.position.x = x
            toaster.addChild(s)
            let toast = box([4.8, 2.4, 0.8], corner: 0.3, KitchenMaterial.matteFood(KitchenPalette.crust), at: 9.6)
            toast.position.x = x
            toaster.addChild(toast)
        }
        let lever = box([1.2, 1.2, 1.6], corner: 0.3, KitchenMaterial.toyPaint(KitchenPalette.rubber), at: 6)
        lever.position.x = 7
        toaster.addChild(lever)
        let ts = BoardLayout3D.position(of: Board.toasterSpace)
        add(toaster, Float(ts.x) + 6, -mz - 6.5)

        // The sugar bowl by its space (a few cubes in it).
        let sb = BoardLayout3D.position(of: Board.sugarBowlSpace)
        let bowl = KitchenProps.bowl(unit: 0.5, tint: KitchenPalette.glazes[1])
        add(bowl, Float(sb.x) + 6.8, Float(sb.z) - 1, y: top)
        let cube = KitchenMaterial.enamel(tint: KitchenPalette.chalk)
        for (dx, dz, yy) in [(-0.8, -0.4, 2.6), (0.9, 0.3, 2.7), (0.1, 0.9, 3.3)] as [(Float, Float, Float)] {
            let c = box([1.3, 1.3, 1.3], corner: 0.2, cube, at: 0)
            c.position = [Float(sb.x) + 6.8 + dx, top + yy, Float(sb.z) - 1 + dz]
            c.orientation = simd_quatf(angle: dx, axis: [0, 1, 0])
            props.addChild(c)
        }

        // The tip jar by its space: the kit's jar with crumbs in it (glass, or a ceramic canister on low phones).
        let tj = BoardLayout3D.position(of: Board.spaces(of: .tipJar).first ?? 24)
        add(KitchenProps.jar(unit: 0.44, fill: KitchenPalette.cookie, level: 0.5), Float(tj.x) + 7.5, Float(tj.z) - 2, y: top)

        // Round the mat: crockery and food on the table, off the near side.
        add(KitchenProps.mug(unit: 1.2, tint: KitchenPalette.glazes[0], coffee: true), -mx - 12, -mz + 14, yaw: 0.6)
        add(KitchenProps.teacup(unit: 1, tint: KitchenPalette.glazes[2]), mx + 13, -mz + 22, yaw: -0.4)
        let plate = KitchenProps.plate(unit: 1)
        add(plate, -mx - 4, -mz - 22)
        add(KitchenProps.cookie(unit: 1.1), -mx - 7, -mz - 23, yaw: 0.4, y: 1)
        add(KitchenProps.cookie(unit: 1.1), -mx - 0.5, -mz - 19.5, yaw: 1.4, y: 1.4)
        add(KitchenProps.saltShaker(unit: 1.1), mx + 10, -mz - 4)
        add(KitchenProps.saltShaker(unit: 1.1, tint: KitchenPalette.rubber), mx + 16, -mz + 2)
        add(KitchenProps.rollingPin(unit: 1.2), 8, -mz - 26, yaw: 0.08)
        add(KitchenProps.lemon(unit: 1.2), mx + 12, 4, yaw: 0.8)
        add(KitchenProps.lemon(unit: 1.2), mx + 17, 11, yaw: -0.5)
        add(KitchenProps.breadLoaf(unit: 1), -mx - 16, 6, yaw: 1.5)
        add(KitchenProps.fork(unit: 1.3), -mx - 7, mz - 10, yaw: 1.57)
        add(KitchenProps.spoon(unit: 1.3), mx + 7, mz - 12, yaw: 1.57)
        KitchenProps.castsShadows(props, false)
        return props
    }

    // MARK: Helpers

    static func float(_ v: SIMD3<Double>) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }

    static func setEnabled(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }
}

/// The RealityView that shows a `Board3DScene`, with a tap on a fork option tile, a pinch to zoom and a drag to
/// slide the table and look around.
struct Board3DView: View {
    let scene: Board3DScene
    let input: BoardSceneInput
    let viewport: BoardViewport
    var onTapSpace: (Int) -> Void
    @State private var pinchStart: Double?
    @State private var dragStart: SIMD2<Double>?
    /// This view's claim on the shared board (`Board3DScene.owner`).
    @State private var owner = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let scene = self.scene, owner = self.owner
        let players = input.players
        RealityView { [scene] content in
            content.camera = .virtual
            // Every player's person built ahead (meshes off the main thread), so putting them on their stands
            // only clones.
            await ToyFigureLook.prewarm(BoardPiece3D.requests(players))
            scene.setUp()
            // The board hangs from this view's own anchor, so tearing down an earlier view never takes it along.
            let anchor = Entity()
            anchor.name = "board-anchor"
            content.add(anchor)
            scene.mount(on: anchor, owner: owner)
            scene.subscription?.cancel()
            scene.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak scene] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated { scene?.update(delta: delta) }
            }
        }
        .gesture(
            SpatialTapGesture()
                .targetedToAnyEntity()
                .onEnded { value in scene.handleTap(on: value.entity) }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    let start = pinchStart ?? scene.zoom
                    pinchStart = start
                    scene.control.zoomOverride = BoardCameraDirector.pinched(from: start, magnification: Double(value.magnification))
                }
                .onEnded { _ in pinchStart = nil }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    // Two fingers pinching move too: the pinch wins.
                    guard pinchStart == nil else { return }
                    let start = dragStart ?? (scene.control.pan ?? .zero)
                    dragStart = start
                    scene.drag(from: start, translation: SIMD2(Double(value.translation.width), Double(value.translation.height)))
                }
                .onEnded { _ in dragStart = nil }
        )
        .onChange(of: input, initial: true) { _, new in scene.apply(new) }
        .onChange(of: viewport, initial: true) { _, new in scene.setViewport(new) }
        .onChange(of: reduceMotion, initial: true) { _, new in scene.reduceMotion = new }
        .onAppear {
            scene.claim(owner)
            scene.onTapSpace = onTapSpace
        }
        .onDisappear { scene.detach(owner: owner) }
        .background(KitchenPalette.wall.color)
        .accessibilityElement()
        .accessibilityLabel(Text("The board"))
        .accessibilityHint(Text("Pinch to zoom out and see the whole board, drag to look around"))
    }
}
#endif
