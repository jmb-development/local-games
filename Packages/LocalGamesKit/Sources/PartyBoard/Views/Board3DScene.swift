#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI

/// The camera choice the player made: nil for the automatic camera, else a zoom from 0 (close on the piece) to
/// 1 (the whole board). Set by a pinch or the whole-board button; cleared when the turn passes on.
@Observable
@MainActor
final class BoardCameraControl {
    var zoomOverride: Double?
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
/// stand by their spaces and a toaster by its own. Pieces are peg figurines in the players' colours and avatar
/// skin, moved (never rebuilt) every rendered frame: they hop space by space along the host's path, glide
/// aside when they share a space, and squash a little as they land. The die tumbles over the mover's head.
///
/// The camera follows the mover close up while it hops, widens at a fork, pulls back between turns and shows the
/// whole board during a standoff; a pinch or the overview button overrides it until the next turn.
/// See `PartyBoard+Board3D.swift` for the layout and camera maths.
@MainActor
final class Board3DScene {
    // Lazy, so a throwaway instance (SwiftUI re-evaluates `@State` defaults) allocates no entities.
    private(set) lazy var root = Entity()
    var subscription: EventSubscription?
    /// A tap on a fork option tile (its space id).
    var onTapSpace: ((Int) -> Void)?

    /// The zoom the player chose (pinch or the whole-board button); the HUD watches it.
    let control = BoardCameraControl()
    /// The zoom on screen now (0 follow ... 1 whole board), for pinches to start from.
    private(set) var zoom: Double = 1

    private lazy var camera = PerspectiveCamera()
    private var isSetUp = false
    private var input: BoardSceneInput?
    private var viewport = BoardViewport(width: 375, height: 667)
    private var overviewPose = BoardCamera.overview(in: BoardViewport(width: 375, height: 667))
    private var time: Double = 0

    // Camera springs.
    private var zoomVelocity: Double = 0
    private var subject: SIMD3<Double>?
    private var subjectVelocity = SIMD3<Double>.zero
    /// The pose on screen: eased toward the wanted one, so a HUD card appearing (which moves the free area)
    /// glides the shot instead of jumping it. Nil snaps on the next frame.
    private var shownPose: BoardCameraPose?

    // What has been animated already.
    private var handledPathSeq = -1
    private var handledRollSeq = -1
    private var handledNoteSeq = -1
    private var zoomTurn: PlayerID?

    private var pieces: [PlayerID: PieceRig] = [:]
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
    static let crumbCount = 14
    /// The die floats this far above a figurine's head.
    static let dieLift: Float = 4.2
    static let dieUnit: Float = 2.2

    private struct PieceRig {
        let root: Entity
        /// The figurine (turned to face its hop, squashed on landing).
        let figure: Entity
        let shadow: Entity
        var position: SIMD3<Double>
        var plan: HopPlan?
        var landedHops = 0
        var squashStart: Double?
        /// The tile height the piece last stood on (its shadow stays on the board while it is in the air).
        var ground: Double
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

        // Lights first: the rig tunes ceramic roughness for materials built after it.
        KitchenLighting.install(on: root, unit: 1, focus: .zero, span: 160, cameraYaw: 0)
        root.addChild(KitchenProps.skyDome(radius: 2400))
        root.addChild(KitchenProps.tableTop(span: 1600, cloth: .wood, unit: 1))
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
            d.position = [0, -0.8 * Self.dieUnit, 0]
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
    }

    func apply(_ new: BoardSceneInput) {
        let old = input
        input = new
        if old?.players != new.players {
            badgeCache.removeAll()
            badgeFor = nil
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
            shownPose = nil
            zoomVelocity = 0
            subjectVelocity = .zero
            subject = new.turn.flatMap { pieces[$0]?.position }
            zoom = BoardCameraDirector.autoZoom(phase: new.phase)
            zoomTurn = new.turn
            return
        }

        if new.turn != zoomTurn {
            zoomTurn = new.turn
            if control.zoomOverride != nil { control.zoomOverride = nil }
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
        // Something happened on the space: a pulse in its tone and, for good news, a pop of crumbs.
        if let seq = new.noteSeq, seq != handledNoteSeq {
            handledNoteSeq = seq
            if new.phase == .event, let mover = new.turn, let space = new.seats.first(where: { $0.id == mover })?.space {
                startPulse(at: space, tone: new.noteTone ?? .neutral)
            }
        }
    }

    /// The board screen went away (a minigame, a bake-off): the next input is treated as a fresh look, so moves
    /// made meanwhile are not replayed when the board comes back.
    func detach() {
        subscription?.cancel()
        subscription = nil
        input = nil
    }

    // MARK: Per frame

    func update(delta: Double) {
        guard isSetUp else { return }
        let dt = min(max(delta, 0), 0.1)
        time += dt
        guard let input else { return }

        // Who stands where (pieces in the air don't count), so pieces sharing a space spread round it.
        for seat in input.seats {
            guard var rig = pieces[seat.id] else { continue }
            if let plan = rig.plan {
                let s = plan.sample(at: time)
                if s.landed > rig.landedHops {
                    rig.landedHops = s.landed
                    rig.squashStart = time
                    rig.ground = plan.points[min(s.landed, plan.points.count - 1)].y
                }
                rig.position = s.position
                rig.figure.orientation = simd_quatf(angle: Float(s.yaw), axis: [0, 1, 0])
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
                    rig.figure.orientation = simd_quatf(angle: Float(BoardLayout3D.restYaw), axis: [0, 1, 0])
                }
            }
            // Landing squash.
            var sy: Float = 1, sxz: Float = 1
            if let start = rig.squashStart {
                let t = (time - start) / 0.2
                if t >= 1 {
                    rig.squashStart = nil
                } else {
                    let k = Float(sin(t * .pi)) * 0.16
                    sy = 1 - k
                    sxz = 1 + k * 0.5
                }
            }
            rig.figure.scale = [sxz, sy, sxz]
            rig.root.position = Self.float(rig.position)
            let height = Float(max(0, rig.position.y - rig.ground))
            rig.shadow.position = [0, -height + 0.04, 0]
            let s = KitchenProps.contactShadowScale(height: height, unit: 1)
            rig.shadow.scale = [s, 1, s]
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
        // Pieces still in the air don't take a place yet; the others make room once they land.
        let here = input.seats.filter { $0.space == seat.space && ($0.id == id || pieces[$0.id]?.plan == nil) }
        let slot = here.firstIndex { $0.id == id } ?? 0
        return BoardLayout3D.piecePosition(space: seat.space, slot: slot, of: here.count)
    }

    private func updateDie(_ input: BoardSceneInput, dt: Double) {
        let showing = input.die != nil && [.moving, .fork, .duel, .event].contains(input.phase)
        guard showing, let mover = input.turn, let rig = pieces[mover], let face = input.die else {
            Self.setEnabled(dieRoot, false)
            diePosition = nil
            return
        }
        let head = Self.float(rig.position) + [0, Float(BoardLayout3D.figureHeight) + Self.dieLift, 0]
        var p = diePosition ?? head
        p += (head - p) * Float(1 - exp(-10 * dt))
        diePosition = p
        var shown = face
        var bounce: Float = 0
        if let start = tumbleStart, time - start < PartyBoard.rollShow {
            let t = time - start
            shown = (Int(t / 0.08) * 5 + face) % 6 + 1
            bounce = Float(abs(sin(t * 11))) * 1.6
            dieRoot.orientation = simd_quatf(angle: Float(t * 13), axis: simd_normalize(SIMD3<Float>(1, 0.6, 0.3)))
        } else {
            tumbleStart = nil
            dieRoot.orientation = simd_quatf(angle: 0.35, axis: [0, 1, 0])
        }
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
        // The roller's name card while they decide (the die takes its place once rolled).
        let badgeWanted: PlayerID? = input.phase == .roll ? input.turn : nil
        if badgeWanted != badgeFor {
            for child in Array(badgeAnchor.children) { child.removeFromParent() }
            if let id = badgeWanted, let card = badgeCard(id, players: input.players) {
                badgeAnchor.addChild(card.clone(recursive: true))
            }
            badgeFor = badgeWanted
        }
        if let id = badgeFor, let rig = pieces[id], !badgeAnchor.children.isEmpty {
            badgeAnchor.position = Self.float(rig.position) + [0, Float(BoardLayout3D.figureHeight) + 5.5, 0]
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
        let wanted = control.zoomOverride ?? BoardCameraDirector.autoZoom(phase: input.phase)
        // Critically damped springs: no jerks when the shot changes.
        let wz = 3.2
        zoomVelocity += ((wanted - zoom) * wz * wz - 2 * wz * zoomVelocity) * dt
        zoom = min(max(zoom + zoomVelocity * dt, 0), 1)
        if let turn = input.turn, let rig = pieces[turn] {
            let goal = SIMD3(rig.position.x, rig.ground, rig.position.z)
            var s = subject ?? goal
            let ws = 5.0
            subjectVelocity += ((goal - s) * ws * ws - subjectVelocity * (2 * ws)) * dt
            s += subjectVelocity * dt
            subject = s
        } else {
            subject = nil
            subjectVelocity = .zero
        }
        let goal = BoardCameraDirector.pose(zoom: zoom, subject: subject, overview: overviewPose, in: viewport)
        let pose = shownPose.map { BoardCameraPose.blend($0, goal, 1 - exp(-7 * dt)) } ?? goal
        shownPose = pose
        placeCamera(pose)
    }

    private func placeCamera(_ pose: BoardCameraPose) {
        camera.look(at: Self.float(pose.target), from: Self.float(pose.eye), relativeTo: nil)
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
        let figure = KitchenProps.figure(player: player.colorIndex, skin: Self.skin(player.displayLook.skin),
                                         unit: Float(BoardLayout3D.figureUnit))
        figure.orientation = simd_quatf(angle: Float(BoardLayout3D.restYaw), axis: [0, 1, 0])
        root.addChild(figure)
        let shadow = KitchenProps.contactShadow(radius: Float(BoardLayout3D.figureBaseRadius) * 1.5)
        root.addChild(shadow)
        root.position = Self.float(BoardLayout3D.centre)
        self.root.addChild(root)
        return PieceRig(root: root, figure: figure, shadow: shadow, position: BoardLayout3D.centre, ground: BoardLayout3D.matTop)
    }

    /// The figurine's head colour from the player's avatar skin (the same eight tones as the avatar painter).
    static func skin(_ index: Int) -> HexColor {
        let tones: [UInt32] = [0xFFDEC4, 0xFACCA8, 0xEDB88C, 0xD69E73, 0xB88057, 0x946342, 0x734A30, 0x543624]
        return HexColor(tones[min(max(index, 0), tones.count - 1)])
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
        card.components.set(BillboardComponent())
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

        // The tip jar by its space: a glass jar with crumbs in it.
        let tj = BoardLayout3D.position(of: 24)
        let jar = Entity()
        let fill = KitchenProps.model(.generateCylinder(height: 3.2, radius: 2.3), KitchenMaterial.matteFood(KitchenPalette.cookie))
        fill.position.y = 1.7
        jar.addChild(fill)
        let glass = KitchenProps.model(.generateCylinder(height: 6.5, radius: 2.6), KitchenMaterial.glass)
        glass.position.y = 3.25
        jar.addChild(glass)
        let lid = KitchenProps.model(.generateCylinder(height: 0.8, radius: 2.7), KitchenMaterial.steel)
        lid.position.y = 6.9
        jar.addChild(lid)
        add(jar, Float(tj.x) + 7.5, Float(tj.z) - 2, y: top)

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

/// The RealityView that shows a `Board3DScene`, with a tap on a fork option tile and a pinch to zoom.
struct Board3DView: View {
    let scene: Board3DScene
    let input: BoardSceneInput
    let viewport: BoardViewport
    var onTapSpace: (Int) -> Void
    @State private var pinchStart: Double?

    var body: some View {
        let scene = self.scene
        RealityView { [scene] content in
            content.camera = .virtual
            scene.setUp()
            content.add(scene.root)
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
        .onChange(of: input, initial: true) { _, new in scene.apply(new) }
        .onChange(of: viewport, initial: true) { _, new in scene.setViewport(new) }
        .onAppear { scene.onTapSpace = onTapSpace }
        .onDisappear { scene.detach() }
        .background(KitchenPalette.wall.color)
        .accessibilityElement()
        .accessibilityLabel(Text("The board"))
        .accessibilityHint(Text("Pinch to zoom out and see the whole board"))
    }
}
#endif
