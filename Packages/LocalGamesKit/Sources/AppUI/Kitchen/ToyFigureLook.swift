#if os(iOS)
import Foundation
import RealityKit
import RealtimeKit
import UIKit
import simd

/// The kitchen games' miniature toy person in RealityKit (docs/ART_DIRECTION.md section 9): the figure of
/// `ToyFigure` (RealtimeKit), one mesh on each joint (`ToyFigure.models`), the whole figure in one material, its
/// palette (`ToyFigurePalette`: team colour, deep, skin, rubber, cream, linen and the blue cuff, each with its own
/// roughness and clearcoat). Ten draws a figure; the chest and the head cast shadows. Built once per palette,
/// outfit and scale, then cloned: every clone shares the meshes and the material. Posed by turning its joint
/// entities (`ToyFigureRig.apply`); nothing is created, scaled or looked up per frame.
@MainActor
public enum ToyFigureLook {
    typealias Fig = ToyFigure

    private static var figures: [String: Entity] = [:]
    private static var meshes: [String: MeshResource] = [:]

    /// The joints, in the order `ToyFigureRig` finds them.
    public static let jointNames = ["chest", "head", "upperLeft", "foreLeft", "upperRight", "foreRight",
                                    "thighLeft", "shinLeft", "thighRight", "shinRight"]

    /// A figure in `palette` and `outfit`, standing on y = 0 and facing +X, drawn at `scale` (the game's
    /// people-to-table scale: the figure is built in its own units, 6 to the cap). The returned entity holds one
    /// child named "body" (lean, bob and tip that; it carries `scale`), which holds the joints (`jointNames`; each
    /// a pivot at its joint, arms and legs hanging down its -Y), each holding its mesh. With a mitt, that forearm
    /// holds two: "mitt" (the forearm in the oven mitt, shown) and "bareForearm" (hidden), swapped by
    /// `ToyFigureRig.showMitt`.
    public static func figure(palette: ToyFigurePalette, outfit: ToyFigure.Outfit = .init(), scale: Float = 1) -> Entity {
        let dressed = outfitKey(outfit)
        let key = "toyFigure-\(palette.key)-\(dressed)-\(scale)-\(KitchenMaterial.quality.rawValue)"
        if let proto = figures[key] { return proto.clone(recursive: true) }
        let root = Entity()
        root.name = "figure"
        let body = Entity()
        body.name = "body"
        body.scale = SIMD3(repeating: scale)
        root.addChild(body)
        var joints: [String: Entity] = [:]
        for name in jointNames {
            let e = Entity()
            e.name = name
            body.addChild(e)
            joints[name] = e
        }

        let material = paint(palette)
        for model in Fig.models(outfit) {
            let meshKey = "\(model.name)-\(dressed)"
            let mesh = meshes[meshKey] ?? meshResource(Fig.mesh(model))
            meshes[meshKey] = mesh
            let e = KitchenProps.model(mesh, material, name: model.name)
            e.components.set(DynamicLightShadowComponent(castsShadow: model.castsShadow))
            e.isEnabled = model.showing != .bare
            joints[model.joint]?.addChild(e)
        }

        ToyFigureRig(root).apply(Fig.standing)
        figures[key] = root
        return root.clone(recursive: true)
    }

    /// Names an outfit in the caches (its meshes depend on nothing else).
    private static func outfitKey(_ outfit: ToyFigure.Outfit) -> String {
        let mitt = outfit.mitt.map { $0 == .left ? "L" : "R" } ?? "none"
        return "cap\(outfit.cap)-band\(outfit.band)-mitt\(mitt)"
    }

    /// The palette's material: each `ToyFigure.Swatch` cell in its colour, roughness and clearcoat. Falls back to
    /// the team's plain toy paint if the textures cannot be made.
    private static func paint(_ palette: ToyFigurePalette) -> any RealityKit.Material {
        guard let texture = KitchenTextures.palette(palette.key, colours: palette.colours) else {
            return KitchenMaterial.toyPaint(palette.paint)
        }
        return KitchenMaterial.palette(texture,
                                       roughness: KitchenTextures.paletteValues("toy-figure-rough",
                                                                                values: ToyFigurePalette.roughnessCells),
                                       clearcoat: KitchenTextures.paletteValues("toy-figure-coat",
                                                                                values: ToyFigurePalette.clearcoatCells),
                                       key: palette.key)
    }

    /// `mesh` as a RealityKit mesh (positions, normals, palette coordinates, triangles).
    public static func meshResource(_ mesh: ToyFigure.Mesh) -> MeshResource? {
        guard !mesh.positions.isEmpty, !mesh.indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(mesh.positions)
        descriptor.normals = MeshBuffers.Normals(mesh.normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(mesh.uvs)
        descriptor.primitives = .triangles(mesh.indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

/// One figure's joints, found once when the figure is placed, then turned every frame from a `ToyFigure.Pose`.
@MainActor
public struct ToyFigureRig {
    public let chest, head: Entity
    public let upperLeft, foreLeft, upperRight, foreRight: Entity
    public let thighLeft, shinLeft, thighRight, shinRight: Entity
    /// The mitt forearm in the oven mitt, and the same forearm bare (nil if the figure has none).
    public let mitt: Entity?
    public let bare: Entity?

    public init(_ figure: Entity) {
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
    public func apply(_ pose: ToyFigure.Pose) {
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

    /// Shows or hides the mitt: the mitt forearm's mesh in the mitt, or the bare one (no-op without a mitt).
    public func showMitt(_ on: Bool) {
        if let mitt, mitt.isEnabled != on { mitt.isEnabled = on }
        if let bare, bare.isEnabled == on { bare.isEnabled = !on }
    }

    private static func set(_ entity: Entity, _ joint: ToyFigure.Joint) {
        let q = joint.rotation
        entity.position = joint.position
        entity.orientation = simd_quatf(ix: q.x, iy: q.y, iz: q.z, r: q.w)
    }
}

/// A figure in the scene: its rig, and what it carries from frame to frame (where it stood, its stride and turn,
/// the drive last applied and where that put the mitt hand). All values; nothing is allocated per frame, and the
/// joints are only turned again when the drive changes. `scale` is the people-to-table scale the figure was built
/// at (`ToyFigureLook.figure`), which its "body" carries.
@MainActor
public struct ToyFigureState {
    typealias Fig = ToyFigure
    public let rig: ToyFigureRig
    public let scale: Float
    public var stride: Float = 0
    public var yaw: Float?
    public var stood: SIMD3<Float>?
    public var drive: ToyFigure.Drive?
    /// The mitt hand (`Drive.gloveSide`) in the body's frame, as last posed.
    public var glove = SIMD3<Float>(0, ToyFigure.hipY, 0)

    /// A jump of the feet this far (world units) in one frame is a hand-over to another spot, not a run.
    public static let jump: Float = 6

    public init(_ figure: Entity, scale: Float) {
        rig = ToyFigureRig(figure)
        self.scale = scale
    }

    /// How much it runs, from how far its feet moved since last frame (`delta` seconds); and the way it moved.
    /// A jump (`jump`) is not a run, and it turns at once.
    public mutating func gait(feet: SIMD3<Float>, delta: Float) -> (run: Float, heading: Float?) {
        var speed: Float = 0
        var heading: Float?
        if let stood, delta > 0 {
            let d = (feet - stood) * SIMD3(1, 0, 1)
            let moved = simd_length(d)
            if moved < Self.jump {
                // In the figure's own units a second (its legs are drawn at `scale`).
                speed = moved / delta / scale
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
    public mutating func turn(toward target: Float?, delta: Float) -> Float {
        var now = yaw ?? target ?? 0
        if let target { now = Fig.turn(now, toward: target, delta: delta) }
        yaw = now
        return now
    }

    /// Sets the figure's entity (feet, turn, scale) and its "body" (tip and lift, about the feet) to `place`,
    /// writing only what changed. The body already carries `scale`, so the entity takes only what is left of
    /// `place.scale` (a figure drawn smaller), and whatever else hangs on the entity (a ring, a contact shadow)
    /// stays its own world size.
    public func place(_ place: ToyFigure.Placement, entity: Entity, body: Entity) {
        let k = scale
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
    public mutating func pose(_ drive: ToyFigure.Drive) {
        guard drive != self.drive else { return }
        let pose = Fig.pose(drive)
        rig.apply(pose)
        glove = pose.gloveHand
        self.drive = drive
    }

    /// Carries the stride, turn and footing over from the figure this one replaces (a team change).
    public mutating func carry(from old: ToyFigureState?) {
        guard let old else { return }
        stride = old.stride
        yaw = old.yaw
        stood = old.stood
    }
}
#endif
