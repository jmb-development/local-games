import Foundation
import GameCore
#if canImport(simd)
import simd
#endif

extension ToyFigure {
    /// The torso of someone with `look`'s build, height and shape, in the chest's frame, as rounded boxes: the torso
    /// itself, then a round middle out in front or a broad chest out to the sides. For keeping a pose's arms clear of
    /// it (Spoon Ball's batter).
    public static func torso(_ look: AvatarLook) -> Torso {
        // Average, lean, stocky; middle, short, tall (the torso's top follows the head most of the way).
        let ts: SIMD2<Float> = look.build == 1 ? [0.9, 0.9] : look.build == 2 ? [1.14, 1.16] : [1, 1]
        let lift: Float = look.height == 1 ? -0.22 : look.height == 2 ? 0.26 : 0
        let top = torsoTop + lift * 0.6
        let depth = torsoDepth * ts.x, width = torsoWidth * ts.y
        var parts: Torso = [([0, (top + torsoBottom) / 2, 0], [depth / 2, (top - torsoBottom) / 2, width / 2], torsoCorner)]
        if look.shape == 1 {
            let half = SIMD3<Float>(depth * 0.46, 0.62, width * 0.48)
            parts.append(([depth * 0.16, 0.3, 0], half, min(half.x, min(half.y, half.z))))
        }
        if look.shape == 2 { parts.append(([0, top - 0.42, 0], [depth / 2 + 0.02, 0.38, width / 2 + 0.14], 0.36)) }
        return parts
    }

    /// Triangles: positions, normals and texture coordinates per vertex, three indices a triangle, front faces
    /// counter-clockwise seen from outside.
    public struct Mesh: Sendable {
        public var positions: [SIMD3<Float>] = []
        public var normals: [SIMD3<Float>] = []
        public var uvs: [SIMD2<Float>] = []
        public var indices: [UInt32] = []

        public init() {}

        public var triangles: Int { indices.count / 3 }

        public mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: SIMD2<Float>) {
            positions.append(p)
            normals.append(n)
            uvs.append(uv)
        }
    }
}
