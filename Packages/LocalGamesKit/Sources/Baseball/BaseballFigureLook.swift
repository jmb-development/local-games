#if os(iOS)
import RealityKit
import UIKit
import AppUI

/// Spoon Ball's players in RealityKit: the toy person of `SpoonBallFigure`, one mesh on each joint
/// (`SpoonBallFigure.models`), the whole figure in one material, its team's toy-paint palette (team colour, deep,
/// skin, rubber, cream, linen and the blue cuff, each with its own roughness and clearcoat). Ten draws a figure;
/// the chest and the head cast shadows. Built once per team and glove hand, then cloned: every clone shares the
/// meshes and the material. Posed by turning its joint entities (`SpoonBallFigureRig.apply`); nothing is created,
/// scaled or looked up per frame.
extension SpoonBallLook {
    typealias Fig = SpoonBallFigure

    private static var figures: [String: Entity] = [:]
    private static var figureMeshes: [String: MeshResource] = [:]

    /// The joints, in the order `SpoonBallFigureRig` finds them.
    private static let jointNames = ["chest", "head", "upperLeft", "foreLeft", "upperRight", "foreRight",
                                     "thighLeft", "shinLeft", "thighRight", "shinRight"]

    /// A team's figure standing on y = 0 and facing +X, the oven mitt on `glove`'s hand. The returned entity holds
    /// one child named "body" (lean, bob and tip that), which holds the joints (`jointNames`; each a pivot at its
    /// joint, arms and legs hanging down its -Y), each holding its mesh. The glove forearm holds two: "mitt" (the
    /// forearm in the oven mitt, shown) and "bareForearm" (hidden), swapped by `SpoonBallFigureRig.showMitt`.
    static func figure(team: Int, glove: SpoonBallFigure.Side) -> Entity {
        let t = min(max(team, 0), 1)
        let key = "figure-\(t)-\(glove == .left ? "L" : "R")-\(KitchenMaterial.quality.rawValue)"
        if let proto = figures[key] { return proto.clone(recursive: true) }
        let root = Entity()
        root.name = "figure"
        let body = Entity()
        body.name = "body"
        // The figure is built in its own units (6 to the cap) and drawn at the people's scale.
        body.scale = SIMD3(repeating: SpoonBallProportions.figure)
        root.addChild(body)
        var joints: [String: Entity] = [:]
        for name in jointNames {
            let e = Entity()
            e.name = name
            body.addChild(e)
            joints[name] = e
        }

        let material = figurePaint(team: t)
        // The band from the team's kit (`SpoonBallPieces.Kind.hasBand`, which the 2D team style agrees with).
        let band = SpoonBallPieces.kind(team: t).hasBand
        for model in Fig.models(band: band, glove: glove) {
            let meshKey = "\(model.name)-\(band)-\(glove == .left ? "L" : "R")"
            let mesh = figureMeshes[meshKey] ?? meshResource(Fig.mesh(model))
            figureMeshes[meshKey] = mesh
            let e = KitchenProps.model(mesh, material, name: model.name)
            e.components.set(DynamicLightShadowComponent(castsShadow: model.castsShadow))
            e.isEnabled = model.showing != .bare
            joints[model.joint]?.addChild(e)
        }

        SpoonBallFigureRig(root).apply(Fig.standing)
        figures[key] = root
        return root.clone(recursive: true)
    }

    /// A team's palette material: each `SpoonBallFigure.Swatch` cell in its colour, with the roughness and
    /// clearcoat the separate materials had (lacquered toy paint, the deeper paint a little duller, matte rubber and
    /// linen). Falls back to the team's plain toy paint if the textures cannot be made.
    private static func figurePaint(team t: Int) -> any RealityKit.Material {
        let style = TeamColor.spoonBall[t]
        func cells<T>(_ value: (Fig.Swatch) -> T) -> [T] {
            (0..<Fig.paletteCells).map { value(Fig.Swatch(rawValue: $0) ?? .paint) }
        }
        let colours = cells { swatch -> HexColor in
            switch swatch {
            case .paint: return style.bright
            case .deep: return style.deep
            case .skin: return KitchenPalette.skin
            case .rubber: return KitchenPalette.rubber
            case .cream: return KitchenPalette.ceramic
            case .linen: return KitchenPalette.linen
            case .cuff: return Tint.hem
            }
        }
        let roughness = cells { swatch -> Float in
            switch swatch {
            case .paint, .skin, .cream: return 0.5
            case .deep: return 0.6
            case .rubber: return 0.75
            case .linen: return 0.95
            case .cuff: return 0.85
            }
        }
        let clearcoat = cells { swatch -> Float in
            switch swatch {
            case .paint, .skin, .cream: return 0.6
            case .deep: return 0.4
            case .rubber, .linen, .cuff: return 0
            }
        }
        let key = "spoonball-figure-\(t)"
        guard let texture = KitchenTextures.palette(key, colours: colours) else {
            return KitchenMaterial.toyPaint(style.bright)
        }
        return KitchenMaterial.palette(texture,
                                       roughness: KitchenTextures.paletteValues("spoonball-figure-rough", values: roughness),
                                       clearcoat: KitchenTextures.paletteValues("spoonball-figure-coat", values: clearcoat),
                                       key: key)
    }

    /// `mesh` as a RealityKit mesh (positions, normals, palette coordinates, triangles).
    static func meshResource(_ mesh: Fig.Mesh) -> MeshResource? {
        guard !mesh.positions.isEmpty, !mesh.indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(mesh.positions)
        descriptor.normals = MeshBuffers.Normals(mesh.normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(mesh.uvs)
        descriptor.primitives = .triangles(mesh.indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

/// One figure's joints, found once when the figure is placed, then turned every frame from a
/// `SpoonBallFigure.Pose`.
@MainActor
struct SpoonBallFigureRig {
    let chest, head: Entity
    let upperLeft, foreLeft, upperRight, foreRight: Entity
    let thighLeft, shinLeft, thighRight, shinRight: Entity
    /// The glove forearm in the oven mitt, and the same forearm bare (nil if the figure has none).
    let mitt: Entity?
    let bare: Entity?

    init(_ figure: Entity) {
        func find(_ name: String) -> Entity { figure.findEntity(named: name) ?? Entity() }
        chest = find("chest")
        head = find("head")
        upperLeft = find("upperLeft")
        foreLeft = find("foreLeft")
        upperRight = find("upperRight")
        foreRight = find("foreRight")
        thighLeft = find("thighLeft")
        shinLeft = find("shinLeft")
        thighRight = find("thighRight")
        shinRight = find("shinRight")
        mitt = figure.findEntity(named: "mitt")
        bare = figure.findEntity(named: "bareForearm")
    }

    /// Turns every joint to `pose` (positions and rotations in the body's frame).
    func apply(_ pose: SpoonBallFigure.Pose) {
        Self.set(chest, pose.chest)
        Self.set(head, pose.head)
        Self.set(upperLeft, pose.upperLeft)
        Self.set(foreLeft, pose.foreLeft)
        Self.set(upperRight, pose.upperRight)
        Self.set(foreRight, pose.foreRight)
        Self.set(thighLeft, pose.thighLeft)
        Self.set(shinLeft, pose.shinLeft)
        Self.set(thighRight, pose.thighRight)
        Self.set(shinRight, pose.shinRight)
    }

    /// Shows or hides the mitt (the batter and the runners carry none; the catcher's hand is in the big one): the
    /// glove forearm's mesh in the mitt, or the bare one.
    func showMitt(_ on: Bool) {
        if let mitt, mitt.isEnabled != on { mitt.isEnabled = on }
        if let bare, bare.isEnabled == on { bare.isEnabled = !on }
    }

    private static func set(_ entity: Entity, _ joint: SpoonBallFigure.Joint) {
        let q = joint.rotation
        entity.position = joint.position
        entity.orientation = simd_quatf(ix: q.x, iy: q.y, iz: q.z, r: q.w)
    }
}

/// A figure in the scene: its rig, and what it carries from frame to frame (where it stood, its stride and turn,
/// whether it has the ball, the drive last applied and where that put the glove hand). All values; nothing is
/// allocated per frame, and the joints are only turned again when the drive changes.
@MainActor
struct SpoonBallFigureState {
    typealias Fig = SpoonBallFigure
    let rig: SpoonBallFigureRig
    var stride: Float = 0
    var yaw: Float?
    var stood: SIMD3<Float>?
    var watch = Fig.BallWatch()
    var drive: Fig.Drive?
    /// The glove hand in the body's frame, as last posed.
    var glove = SIMD3<Float>(0, Fig.hipY, 0)

    init(_ figure: Entity) { rig = SpoonBallFigureRig(figure) }

    /// How much it runs, from how far its feet moved since last frame (`delta` seconds); and the way it moved.
    /// A jump across the table (a runner's slot handed to another runner) is not a run, and it turns at once.
    mutating func gait(feet: SIMD3<Float>, delta: Float) -> (run: Float, heading: Float?) {
        var speed: Float = 0
        var heading: Float?
        if let stood, delta > 0 {
            let d = (feet - stood) * SIMD3(1, 0, 1)
            let moved = simd_length(d)
            if moved < 6 {
                // In the figure's own units a second (its legs are drawn at the people's scale).
                speed = moved / delta / SpoonBallProportions.figure
                heading = Fig.yaw(facing: d)
            } else {
                yaw = nil
            }
        }
        stood = feet
        let run = Fig.running(speed: speed)
        stride = Fig.advance(stride: stride, speed: run > 0 ? speed : 0, delta: delta)
        return (run, heading)
    }

    /// Turns toward `target` (eased; at once the first time), returning the turn now.
    mutating func turn(toward target: Float?, delta: Float) -> Float {
        var now = yaw ?? target ?? 0
        if let target { now = Fig.turn(now, toward: target, delta: delta) }
        yaw = now
        return now
    }

    /// Sets the figure's entity (feet, turn, scale) and its "body" (tip and lift, about the feet) to `place`,
    /// writing only what changed. The body already carries the people's scale (`SpoonBallProportions`), so the
    /// entity takes only what is left of `place.scale` (the catcher's crouch), and the ring, contact shadow and
    /// token on it stay their own world size.
    func place(_ place: Fig.Placement, entity: Entity, body: Entity) {
        let k = SpoonBallProportions.figure
        if simd_distance(entity.position, place.feet) > 0.0001 { entity.position = place.feet }
        let turn = simd_quatf(angle: place.yaw, axis: [0, 1, 0])
        if !Self.same(entity.orientation, turn) { entity.orientation = turn }
        let rest = place.scale / k
        if abs(entity.scale.x - rest) > 0.0001 { entity.scale = SIMD3(repeating: rest) }
        let lift = SIMD3<Float>(0, place.lift * k, 0)
        if simd_distance(body.position, lift) > 0.0001 { body.position = lift }
        let tip = simd_quatf(angle: -place.tip, axis: [0, 0, 1])
        if !Self.same(body.orientation, tip) { body.orientation = tip }
    }

    /// Whether two turns are the same to well under a tenth of a degree (either sign of the quaternion).
    private static func same(_ a: simd_quatf, _ b: simd_quatf) -> Bool {
        abs(simd_dot(a.vector, b.vector)) > 1 - 1e-7
    }

    /// Poses the joints for `drive` (only when it changed).
    mutating func pose(_ drive: Fig.Drive) {
        guard drive != self.drive else { return }
        let pose = Fig.pose(drive)
        rig.apply(pose)
        glove = pose.gloveHand
        self.drive = drive
    }

    /// Carries the stride, turn and footing over from the figure this one replaces (a team change).
    mutating func carry(from old: SpoonBallFigureState?) {
        guard let old else { return }
        stride = old.stride
        yaw = old.yaw
        stood = old.stood
    }
}
#endif
