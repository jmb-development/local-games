#if os(iOS)
import GameCore
import RealityKit
import RealtimeKit
import simd
import AppUI

/// Someone on the board: their own character, a ring in their colour at their feet and a shadow, and how they move.
@MainActor
struct StagePerson {
    /// Bigger than life beside the spaces, so faces read on a phone.
    static let scale: Float = 1.85
    /// The board's camera looks down on people: heads tip back so it sees faces.
    static let lookUp: Float = 0.3

    /// What someone is doing, when it isn't walking.
    enum Mood: Equatable { case standing, cheering, sulking, thinking }

    let root = Entity()
    /// The person, stretched and squashed about their feet.
    private let body = Entity()
    private var figure: Entity?
    private var state: ToyFigureState?
    private var look: AvatarLook?
    private let ring: Entity
    private let shadow: Entity
    /// Butter on their hands, while Butterfingers is on them.
    private let butter: Entity

    var position: SIMD3<Double>
    /// The height of what is under them (the shadow and ring stay down there while they are in the air).
    var ground: Double
    var walk: StageWalk?
    var mood = Mood.standing
    private var landed = 0
    private var landedAt: Double?
    private var depth = StageBounce.land
    private var phase: Double

    init(_ player: PlayerInfo, at position: SIMD3<Double>) {
        self.position = position
        ground = position.y
        phase = Double(player.colorIndex) * 1.3
        ring = MapProps.ring(radius: 3.5, width: 0.7, colour: PlayerTint(index: player.colorIndex).hex)
        shadow = KitchenProps.contactShadow(radius: 3.6)
        butter = MapProps.butterPat()
        butter.isEnabled = false
        root.name = "person"
        for e in [ring, shadow, body, butter] { root.addChild(e) }
    }

    static func palette(_ player: PlayerInfo) -> ToyFigurePalette {
        let index = PlayerTint.wrappedIndex(player.colorIndex)
        return ToyFigurePalette(key: "party-\(index)", paint: PlayerTint(index: index).hex, deep: PlayerTint(buttonIndex: index).hex)
    }

    /// The person's own head and hair: no cap, no mitt.
    static let outfit = ToyFigure.Outfit(cap: false)

    /// The figures to build ahead (`ToyFigureLook.prewarm`).
    static func requests(_ players: [PlayerInfo]) -> [ToyFigureLook.Request] {
        players.map { ToyFigureLook.Request(palette: palette($0), outfit: outfit, scale: scale, look: $0.displayLook) }
    }

    /// Puts the character on, or changes it when their look has changed. Clones what the prewarm built.
    mutating func dress(_ player: PlayerInfo) {
        guard look != player.displayLook else { return }
        look = player.displayLook
        figure?.removeFromParent()
        let new = ToyFigureLook.figure(palette: Self.palette(player), outfit: Self.outfit, scale: Self.scale, look: player.displayLook)
        if !GraphicsSettings.profile.castsKeyShadows { KitchenProps.castsShadows(new, false) }
        body.addChild(new)
        var s = ToyFigureState(new, scale: Self.scale)
        s.carry(from: state)
        figure = new
        state = s
    }

    var isButtered: Bool {
        get { butter.isEnabled }
        nonmutating set { if butter.isEnabled != newValue { butter.isEnabled = newValue } }
    }

    /// Sets off along `walk`.
    mutating func go(_ walk: StageWalk) {
        self.walk = walk
        landed = 0
    }

    /// Draws them at `time`: along their walk, or easing to `rest` and turned to `facing` (radians about +y, a figure
    /// faces +x at 0).
    mutating func update(time: Double, dt: Double, rest: SIMD3<Double>, facing: Double, isTurn: Bool, calm: Bool) {
        var turnTo = facing, run: Float = 0, height = 1.0, lean = 0.0, isUp = false, slides = false
        if let walk {
            let s = walk.sample(at: time)
            position = s.position
            if s.landed > landed {
                landed = s.landed
                landedAt = time
                depth = s.isDone ? StageBounce.land : StageBounce.pass
                ground = walk.legs[min(s.landed, walk.legs.count) - 1].to.y
            }
            if s.heading != .zero {
                turnTo = atan2(-s.heading.y, s.heading.x)
                switch s.step {
                case .hop:
                    isUp = true
                    run = 1
                    if !calm {
                        height *= StageBounce.stretch(s.progress)
                        lean = StageBounce.lean(s.progress)
                    }
                case .launch: isUp = true
                case .slide: slides = true
                }
            }
            if s.isDone { self.walk = nil }
        } else {
            let gap = rest - position
            position += gap * (1 - exp(-10 * dt))
            ground = rest.y
        }
        if let at = landedAt {
            let age = time - at
            if age > StageBounce.settle || calm { landedAt = nil } else { height *= StageBounce.squash(since: age, depth: depth) }
        }

        var drive = ToyFigure.Drive()
        let sway = sin(time * 1.7 + phase)
        if isUp, run == 0 {
            // Thrown up: arms and legs out.
            drive.glove = [0.3, 5.4, -1.7]
            drive.hand = [0.3, 5.4, 1.7]
            drive.run = 0.5
            drive.stride = Float(time * 14)
        } else if isUp {
            drive.run = 0.9
            drive.stride = landed % 2 == 0 ? .pi / 2 : -.pi / 2
        } else if slides {
            drive.crouch = 1.1
            drive.lean = -0.35
            drive.ankles = ([1.7, 0.5, -0.5], [1.7, 0.5, 0.5])
            drive.glove = [0.2, 4.9, -1.6]
            drive.hand = [0.2, 4.9, 1.6]
        } else {
            switch mood {
            case .standing:
                drive.twist = Float(sway) * 0.05
                drive.look = Float(sin(time * 0.6 + phase * 2)) * 0.18
            case .cheering:
                let pump = Float(abs(sin(time * 8)))
                drive.glove = [0.35, 4.9 + pump * 0.7, -1.0]
                drive.hand = [0.35, 4.9 + pump * 0.7, 1.0]
                drive.crouch = 0.35 * (1 - pump)
            case .sulking:
                drive.crouch = 0.25
                drive.lean = 0.3
                drive.look = Float(sin(time * 2.6)) * 0.3
            case .thinking:
                drive.hand = [0.95, 3.75, 0.35]
                drive.look = Float(sin(time * 1.3)) * 0.3
            }
        }
        if var s = state {
            let yaw = s.turn(toward: Float(turnTo), delta: Float(dt), most: 14)
            pose(drive, &s, lookUp: isUp || slides ? 0.12 : mood == .sulking ? 0.02 : Self.lookUp)
            state = s
            let width = Float(StageBounce.width(forHeight: height))
            body.scale = [width, Float(height), width]
            body.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: Float(-lean), axis: [0, 0, 1])
        }
        root.position = SIMD3<Float>(position)
        let lift = Float(max(0, position.y - ground))
        shadow.position.y = 0.06 - lift
        KitchenProps.settleContactShadow(shadow, height: lift, unit: 1)
        ring.position.y = 0.1 - lift
        let wide = isTurn ? 1.25 + 0.06 * Float(sin(time * 5)) : 1
        ring.scale = [wide, 1, wide]
        if butter.isEnabled { butter.position = [0, 13.4 + Float(sin(time * 3 + phase)) * 0.4, 0] }
    }

    private func pose(_ drive: ToyFigure.Drive, _ s: inout ToyFigureState, lookUp: Float) {
        guard drive != s.drive else { return }
        var pose = ToyFigure.pose(drive)
        pose.head.rotation = pose.head.rotation * Quat(angle: lookUp, axis: [0, 0, 1])
        s.rig.apply(pose)
        s.drive = drive
    }
}

/// The number block over someone's head: it whirls through 1 to 8 and stops on what they rolled.
@MainActor
struct StageDie {
    static let size: Float = 5.4
    let root = Entity()
    private let faces: [Entity]
    private(set) var number = 1

    init() {
        root.name = "die"
        let body = MeshResource.generateBox(size: Self.size, cornerRadius: 0.8)
        let face = MeshResource.generatePlane(width: Self.size * 0.86, height: Self.size * 0.86)
        let paint = KitchenMaterial.toyPaint(KitchenPalette.chalk)
        faces = (1...PartyBoard.dieSides).map { n in
            let die = Entity()
            die.addChild(KitchenProps.model(body, paint, name: "block"))
            if let texture = StageText.decal("\(n)") {
                let ink = KitchenMaterial.unlitTexture(texture, tint: DesignTokens.Accent.boxRed.light, key: "die-\(n)")
                for k in 0..<6 {
                    let side = KitchenProps.model(face, ink, name: "mark")
                    let turn = k < 4 ? simd_quatf(angle: Float(k) * .pi / 2, axis: [0, 1, 0])
                        : simd_quatf(angle: k == 4 ? -.pi / 2 : .pi / 2, axis: [1, 0, 0])
                    side.orientation = turn
                    side.position = turn.act([0, 0, Self.size / 2 + 0.03])
                    die.addChild(side)
                }
            }
            die.isEnabled = n == 1
            return die
        }
        for f in faces { root.addChild(f) }
        KitchenProps.castsShadows(root, false)
        root.isEnabled = false
    }

    mutating func show(_ n: Int) {
        guard n != number, faces.indices.contains(n - 1) else { return }
        faces[number - 1].isEnabled = false
        faces[n - 1].isEnabled = true
        number = n
    }
}

/// Crumbs that fly up and fall, for good news and bad.
@MainActor
struct StageBurst {
    private struct Bit {
        let entity: ModelEntity
        var position = SIMD3<Float>.zero, velocity = SIMD3<Float>.zero
        var spin: Float = 0
    }

    let root = Entity()
    private var bits: [Bit]
    private var start: Double?
    private var floor: Float = 0
    static let life = 1.5

    init(colours: [HexColor], size: Float, count: Int) {
        let mesh = MeshResource.generateBox(size: size, cornerRadius: size * 0.3)
        bits = (0..<count).map { k in
            let e = KitchenProps.model(mesh, KitchenMaterial.matteFood(colours[k % colours.count]), name: "bit")
            e.isEnabled = false
            return Bit(entity: e)
        }
        for b in bits { root.addChild(b.entity) }
        KitchenProps.castsShadows(root, false)
    }

    mutating func go(at p: SIMD3<Float>, time: Double, up: Float = 34, out: Float = 12) {
        start = time
        floor = p.y + 0.3
        for i in bits.indices {
            // The same scatter every time: nothing here needs to be random.
            let a = Float(i) * 2.399, reach = 0.4 + 0.6 * Float((i * 7) % 11) / 10
            bits[i].position = p + [0, 2, 0]
            bits[i].velocity = [cos(a) * out * reach, up * (0.65 + 0.35 * Float((i * 5) % 7) / 6), sin(a) * out * reach]
            bits[i].spin = (Float((i * 3) % 9) - 4) * 2.4
            bits[i].entity.isEnabled = true
        }
    }

    mutating func update(time: Double, dt: Double) {
        guard let start else { return }
        let age = time - start
        guard age < Self.life else {
            self.start = nil
            for b in bits { b.entity.isEnabled = false }
            return
        }
        let fade = Float(min(1, (Self.life - age) / 0.35)), step = Float(dt)
        for i in bits.indices {
            if bits[i].position.y > floor || bits[i].velocity.y > 0 {
                bits[i].velocity.y -= 95 * step
                bits[i].position += bits[i].velocity * step
                bits[i].entity.orientation = simd_quatf(angle: bits[i].spin * Float(age), axis: simd_normalize([0.4, 1, 0.3]))
            }
            bits[i].position.y = max(bits[i].position.y, floor)
            bits[i].entity.position = bits[i].position
            bits[i].entity.scale = SIMD3(repeating: max(fade, 0.01))
        }
    }
}
#endif
