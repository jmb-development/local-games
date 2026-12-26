import Foundation
#if canImport(simd)
import simd
#endif

extension TinyPerson {
    /// Everything RealityKit needs of a person: the skinned body in its `rest` pose, the head in its bone's frame, and how
    /// the painted face is shaded. The same for every player with the same `Person.key`, whatever their colours.
    public struct Model: Sendable {
        public var body: TinyMesh
        public var head: TinyMesh
        public var faceLight: TinyPaint.FaceLight
        public var triangles: Int { body.triangles + head.triangles }
    }

    public static func model(_ person: Person, _ detail: Detail) -> Model {
        let body = body(person, detail), head = head(person, detail)
        return Model(body: body, head: head.mesh, faceLight: head.light)
    }

    /// How `bone` moves what is on it from the `rest` pose to `pose`.
    public static func move(_ bone: Bone, to pose: Pose) -> ToyFigure.Joint {
        let from = rest[bone], to = pose[bone], turn = to.rotation * from.rotation.conjugate
        return Joint(to.position - turn.act(from.position), turn)
    }
}

extension TinyPerson.Model {
    /// Both meshes as one, bent into `pose` the way the phone's skinning bends them (for previews and tests).
    public func posed(_ pose: TinyPerson.Pose) -> TinyMesh {
        let moves = TinyPerson.Bone.allCases.map { TinyPerson.move($0, to: pose) }
        var all = body
        for i in all.positions.indices {
            let a = moves[Int(all.bones[i].x)], b = moves[Int(all.bones[i].y)], w = all.weights[i]
            all.positions[i] = a.point(all.positions[i]) * w + b.point(all.positions[i]) * (1 - w)
            all.normals[i] = simd_normalize(a.rotation.act(all.normals[i]) * w + b.rotation.act(all.normals[i]) * (1 - w))
        }
        var top = head
        for i in top.positions.indices {
            top.positions[i] = pose.head.point(top.positions[i])
            top.normals[i] = pose.head.rotation.act(top.normals[i])
        }
        all.add(top)
        return all
    }
}
