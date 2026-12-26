#if os(iOS)
import Foundation
import GameCore
import RealityKit
import RealtimeKit
import UIKit
import simd

/// The tiny people (`TinyPerson`, RealtimeKit) in RealityKit: a skinned body and a head, in one material with one painted
/// texture (`TinyPaint`), so two draws a person. Built once for each look and set of colours, then cloned: clones share
/// meshes and material, and are posed by `TinyPersonRig`.
@MainActor
public enum TinyPersonLook {
    private static var figures: [String: Entity] = [:]
    private static var meshes: [String: (body: MeshResource, head: MeshResource, light: TinyPaint.FaceLight)] = [:]
    private static var materials: [String: any RealityKit.Material] = [:]
    private static var values: [String: TextureResource] = [:]
    /// The up-close ones made so far, oldest first: a player trying on hats makes a new one with every tap, each with a
    /// texture of a few megabytes, so only the last few are kept.
    private static var closeUps: [(figure: String, shape: String, paint: String)] = []
    private static let mostCloseUps = 8

    /// `person` in `colours`, standing on y = 0 and facing +X, drawn at `scale`. The returned entity ("figure") holds one
    /// child, "body" (lean, bob and tip that; it carries `scale`), which holds the skinned mesh ("skin") and "head".
    static func figure(_ person: TinyPerson.Person, colours: TinyPaint.Colours, detail: TinyPerson.Detail,
                       scale: Float = 1) -> Entity {
        let (shape, paint) = keys(person, colours, detail), key = "\(paint)-\(scale)"
        if let proto = figures[key] { return proto.clone(recursive: true) }
        let root = Entity(), body = Entity()
        root.name = "figure"
        body.name = "body"
        body.scale = SIMD3(repeating: scale)
        root.addChild(body)
        guard let mesh = mesh(person, detail, key: shape) else { return root }
        let look = material(person.look, colours, light: mesh.light, detail, key: paint)
        let skin = ModelEntity(mesh: mesh.body, materials: [look])
        skin.name = "skin"
        let head = ModelEntity(mesh: mesh.head, materials: [look])
        head.name = "head"
        for part in [skin, head] {
            part.components.set(DynamicLightShadowComponent(castsShadow: true))
            body.addChild(part)
        }
        TinyPersonRig(root).apply(TinyPerson.standing)
        figures[key] = root
        if detail == .close {
            closeUps.append((key, shape, paint))
            if closeUps.count > mostCloseUps {
                let old = closeUps.removeFirst()
                figures[old.figure] = nil
                if !closeUps.contains(where: { $0.paint == old.paint }) { materials[old.paint] = nil }
                if !closeUps.contains(where: { $0.shape == old.shape }) { meshes[old.shape] = nil }
            }
        }
        return root.clone(recursive: true)
    }

    /// `figure`, its triangles and its texture's pixels worked out off the main thread, so a screen that changes a look at
    /// every tap never waits for them.
    static func made(_ person: TinyPerson.Person, colours: TinyPaint.Colours, detail: TinyPerson.Detail,
                     scale: Float = 1) async -> Entity {
        let (shape, paint) = keys(person, colours, detail)
        if meshes[shape] == nil || materials[paint] == nil {
            let light = meshes[shape]?.light
            let (model, bitmap) = await Task.detached(priority: .userInitiated) {
                let model = light == nil ? TinyPerson.model(person, detail) : nil
                return (model, TinyPaint.bitmap(person.look, colours, light: light ?? model?.faceLight ?? .open,
                                                size: textureSize(detail)))
            }.value
            if let model, meshes[shape] == nil { keep(model, key: shape) }
            if materials[paint] == nil { _ = material(bitmap, key: paint) }
        }
        return figure(person, colours: colours, detail: detail, scale: scale)
    }

    private static func keys(_ person: TinyPerson.Person, _ colours: TinyPaint.Colours,
                             _ detail: TinyPerson.Detail) -> (shape: String, paint: String) {
        let shape = "\(person.key)-\(detail.rawValue)"
        return (shape, "\(shape)-\(faceKey(person.look))-\(colours.hashValue)-\(KitchenMaterial.quality.rawValue)")
    }

    /// The parts of a look that only its painted face shows.
    private static func faceKey(_ look: AvatarLook) -> String {
        "e\(look.eyes)-m\(look.mouth)-b\(look.brows)-f\(look.facialHair)-x\(look.extra)"
    }

    private static func mesh(_ person: TinyPerson.Person, _ detail: TinyPerson.Detail,
                             key: String) -> (body: MeshResource, head: MeshResource, light: TinyPaint.FaceLight)? {
        if let hit = meshes[key] { return hit }
        keep(TinyPerson.model(person, detail), key: key)
        return meshes[key]
    }

    private static func keep(_ model: TinyPerson.Model, key: String) {
        guard let body = resource(model.body, skinned: true), let head = resource(model.head, skinned: false) else { return }
        meshes[key] = (body, head, model.faceLight)
    }

    /// The skeleton's joints: one that never moves, so that every bone's place is given in the figure's own frame, and
    /// then the bones.
    static let jointNames = ["root"] + TinyPerson.Bone.allCases.map(\.name)

    /// `mesh` for RealityKit; `skinned`, every vertex following its two bones.
    static func resource(_ mesh: TinyMesh, skinned: Bool) -> MeshResource? {
        guard !mesh.positions.isEmpty, !mesh.indices.isEmpty else { return nil }
        var part = MeshResource.Part(id: "part", materialIndex: 0)
        part.positions = MeshBuffers.Positions(mesh.positions)
        part.normals = MeshBuffers.Normals(mesh.normals)
        part.textureCoordinates = MeshBuffers.TextureCoordinates(mesh.uvs)
        part.triangleIndices = MeshBuffers.TriangleIndices(mesh.indices)
        var contents = MeshResource.Contents()
        if skinned {
            let rest = [Transform.identity] + TinyPerson.Bone.allCases.map { Transform(TinyPerson.rest[$0]) }
            let parents: [Int?] = [nil] + TinyPerson.Bone.allCases.map { _ -> Int? in 0 }
            guard let skeleton = MeshResource.Skeleton(id: "bones", jointNames: jointNames,
                                                       inverseBindPoseMatrices: rest.map(\.matrix.inverse),
                                                       restPoseTransforms: rest,
                                                       parentIndices: parents)
            else { return nil }
            contents.skeletons = [skeleton]
            part.skeletonID = skeleton.id
            var influences: [MeshJointInfluence] = []
            influences.reserveCapacity(mesh.positions.count * 2)
            for (bones, weight) in zip(mesh.bones, mesh.weights) {
                influences.append(MeshJointInfluence(jointIndex: Int(bones.x) + 1, weight: weight))
                influences.append(MeshJointInfluence(jointIndex: Int(bones.y) + 1, weight: 1 - weight))
            }
            part.jointInfluences = MeshResource.JointInfluences(influences: MeshBuffers.JointInfluences(influences),
                                                                influencesPerVertex: 2)
        }
        contents.models = [MeshResource.Model(id: "model", parts: [part])]
        contents.instances = [MeshResource.Instance(id: "instance", model: "model")]
        return try? MeshResource.generate(from: contents)
    }

    // MARK: Paint

    static func material(_ look: AvatarLook, _ colours: TinyPaint.Colours, light: TinyPaint.FaceLight,
                         _ detail: TinyPerson.Detail, key: String) -> any RealityKit.Material {
        if let hit = materials[key] { return hit }
        return material(TinyPaint.bitmap(look, colours, light: light, size: textureSize(detail)), key: key)
    }

    private nonisolated static func textureSize(_ detail: TinyPerson.Detail) -> Int { detail == .close ? 1024 : 512 }

    private static func material(_ bitmap: TinyPaint.Bitmap, key: String) -> any RealityKit.Material {
        guard let texture = texture(bitmap, name: "tiny-person-\(key)", raw: false) else {
            return KitchenMaterial.toyPaint(KitchenPalette.linen)
        }
        let material = KitchenMaterial.palette(texture, roughness: numbers("rough", roughness),
                                               clearcoat: numbers("coat", clearcoat), key: nil)
        materials[key] = material
        return material
    }

    /// Matte cloth and rubber, soft skin, a sheen on hair (any glossier and it looks like plastic), a gloss on glasses.
    private nonisolated static func roughness(_ s: TinyPerson.Swatch) -> Float {
        switch s {
        case .skin: return 0.58
        case .hair: return 0.62
        case .buzz: return 0.70
        case .shoe: return 0.45
        case .sole: return 0.60
        case .dark, .gold: return 0.28
        case .shirt, .trim, .cream, .trousers: return 0.76
        case .sock, .under, .hat, .hatTrim, .spare: return 0.86
        }
    }
    private nonisolated static func clearcoat(_ s: TinyPerson.Swatch) -> Float {
        switch s {
        case .skin: return 0.05
        case .hair: return 0.06
        case .shoe: return 0.30
        case .dark, .gold: return 0.60
        default: return 0
        }
    }

    private static func numbers(_ name: String, _ value: (TinyPerson.Swatch) -> Float) -> TextureResource? {
        if let hit = values[name] { return hit }
        let made = texture(TinyPaint.values(value), name: "tiny-person-\(name)", raw: true)
        values[name] = made
        return made
    }

    private static func texture(_ bitmap: TinyPaint.Bitmap, name: String, raw: Bool) -> TextureResource? {
        var bytes = bitmap.rgba
        let n = bitmap.size
        guard let space = CGColorSpace(name: raw ? CGColorSpace.linearSRGB : CGColorSpace.sRGB) else { return nil }
        let image = bytes.withUnsafeMutableBytes { pixels -> CGImage? in
            CGContext(data: pixels.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        guard let image else { return nil }
        return try? TextureResource(image: image, withName: name, options: .init(semantic: raw ? .raw : .color))
    }
}

/// One tiny person's moving parts, found once when it is placed, then set every frame from a `TinyPerson.Pose`.
@MainActor
public struct TinyPersonRig {
    private let skin: ModelEntity?
    private let head: Entity?

    public init(_ figure: Entity) {
        skin = figure.findEntity(named: "skin") as? ModelEntity
        head = figure.findEntity(named: "head")
    }

    /// Bends the body to `pose` and turns the head.
    public func apply(_ pose: TinyPerson.Pose) {
        head?.transform = Transform(pose.head)
        skin?.jointTransforms = [Transform.identity] + TinyPerson.Bone.allCases.map {
            var t = Transform(pose[$0])
            t.scale.y = pose.stretch($0)
            return t
        }
    }
}

extension Transform {
    init(_ joint: ToyFigure.Joint) {
        let q = joint.rotation
        self.init(scale: .one, rotation: simd_quatf(ix: q.x, iy: q.y, iz: q.z, r: q.w), translation: joint.position)
    }
}
#endif
