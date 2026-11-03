#if os(iOS)
import RealityKit
import simd

/// Procedural meshes for the kitchen kit: a lathe (turned crockery), a torus segment (handles) and a flat ring.
/// Front faces and normals agree, so materials need no `faceCulling` changes.
@MainActor
public enum KitchenMeshes {
    /// A surface of revolution around +Y. `profile` points are (radius, height), in order; the side facing the
    /// profile's right-hand normal is the front (outward for a profile that runs upward, upward for one that runs
    /// inward). Start at (0, y) for a closed bottom and end at (0, y) for a closed top. Repeat a point to make a
    /// hard edge there (a lip, a foot ring). UVs: u around, v along the profile.
    ///
    ///     // a simple cup: floor, outer wall, lip, inner wall, inner floor
    ///     KitchenMeshes.lathe(profile: [[0, 0], [3, 0], [3, 0], [3, 8], [2.7, 8], [2.7, 0.6], [0, 0.6]])
    public static func lathe(profile: [SIMD2<Float>], segments: Int = 24) -> MeshResource? {
        let n = profile.count
        guard n >= 2, segments >= 3 else { return nil }
        var lengths: [Float] = [0]
        for i in 1..<n { lengths.append(lengths[i - 1] + simd_length(profile[i] - profile[i - 1])) }
        let total = max(lengths[n - 1], 1e-6)
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        positions.reserveCapacity(n * (segments + 1))
        for i in 0..<n {
            let t = profileTangent(profile, i)
            var nn = SIMD2<Float>(t.y, -t.x)
            let len = simd_length(nn)
            nn = len > 1e-6 ? nn / len : SIMD2<Float>(1, 0)
            for j in 0...segments {
                let a = Float(j) / Float(segments) * 2 * .pi
                let c = cos(a), s = sin(a)
                positions.append(SIMD3<Float>(profile[i].x * c, profile[i].y, profile[i].x * s))
                normals.append(SIMD3<Float>(nn.x * c, nn.y, nn.x * s))
                uvs.append(SIMD2<Float>(Float(j) / Float(segments), lengths[i] / total))
            }
        }
        let cols = segments + 1
        var indices: [UInt32] = []
        indices.reserveCapacity((n - 1) * segments * 6)
        for i in 0..<(n - 1) where profile[i] != profile[i + 1] {
            for j in 0..<segments {
                let a = UInt32(i * cols + j), b = a + 1
                let c = UInt32((i + 1) * cols + j), d = c + 1
                indices += [a, c, b, b, c, d]
            }
        }
        return mesh(positions, normals, uvs, indices)
    }

    /// A torus segment in the XY plane, centred on the origin, sweeping `sweep` radians centred on +X (a mug
    /// handle with `sweep` about 200 degrees, placed so both ends sink into the mug wall).
    public static func torus(major: Float, minor: Float, sweep: Float = 2 * .pi, segments: Int = 16,
                             sides: Int = 10) -> MeshResource? {
        guard segments >= 2, sides >= 3 else { return nil }
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        for i in 0...segments {
            let u = -sweep / 2 + sweep * Float(i) / Float(segments)
            let centre = SIMD3<Float>(major * cos(u), major * sin(u), 0)
            for k in 0...sides {
                let v = Float(k) / Float(sides) * 2 * .pi
                let normal = SIMD3<Float>(cos(v) * cos(u), cos(v) * sin(u), sin(v))
                positions.append(centre + normal * minor)
                normals.append(normal)
                uvs.append(SIMD2<Float>(Float(i) / Float(segments), Float(k) / Float(sides)))
            }
        }
        let cols = sides + 1
        var indices: [UInt32] = []
        for i in 0..<segments {
            for k in 0..<sides {
                let a = UInt32(i * cols + k), b = a + 1
                let c = UInt32((i + 1) * cols + k), d = c + 1
                appendFacing(&indices, positions, normals, a, c, b)
                appendFacing(&indices, positions, normals, b, c, d)
            }
        }
        return mesh(positions, normals, uvs, indices)
    }

    /// A flat ring (or an arc from angle `from` to `to`) in the XZ plane facing up, visible from both sides.
    public static func ring(radius: Float, width: Float, from: Float = 0, to: Float = 2 * .pi,
                            segments: Int = 48) -> MeshResource? {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        let inner = radius - width / 2, outer = radius + width / 2
        for i in 0...segments {
            let a = from + (to - from) * Float(i) / Float(segments)
            positions.append(SIMD3<Float>(cos(a) * inner, 0, sin(a) * inner))
            positions.append(SIMD3<Float>(cos(a) * outer, 0, sin(a) * outer))
            normals += [SIMD3<Float>(0, 1, 0), SIMD3<Float>(0, 1, 0)]
            uvs += [SIMD2<Float>(Float(i) / Float(segments), 0), SIMD2<Float>(Float(i) / Float(segments), 1)]
        }
        for i in 0..<segments {
            let a = UInt32(i * 2)
            indices += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
            indices += [a, a + 1, a + 2, a + 1, a + 3, a + 2]
        }
        return mesh(positions, normals, uvs, indices)
    }

    /// The (radius, height) points of a circular arc, for lathe profiles: centre `centre`, from `fromAngle` to
    /// `toAngle` (radians, 0 = +radius, pi/2 = up), `steps` segments.
    public static func arc(centre: SIMD2<Float>, radius: Float, fromAngle: Float, toAngle: Float,
                           steps: Int = 8) -> [SIMD2<Float>] {
        (0...steps).map { k in
            let a = fromAngle + (toAngle - fromAngle) * Float(k) / Float(steps)
            return centre + SIMD2<Float>(cos(a), sin(a)) * radius
        }
    }

    // MARK: Private

    private static func profileTangent(_ p: [SIMD2<Float>], _ i: Int) -> SIMD2<Float> {
        let n = p.count
        if i == 0 { return p[1] - p[0] }
        if i == n - 1 { return p[n - 1] - p[n - 2] }
        if p[i + 1] == p[i] { return p[i] - p[i - 1] }        // hard edge: this copy belongs to the segment before
        if p[i - 1] == p[i] { return p[i + 1] - p[i] }        // and this one to the segment after
        return p[i + 1] - p[i - 1]
    }

    private static func appendFacing(_ indices: inout [UInt32], _ positions: [SIMD3<Float>], _ normals: [SIMD3<Float>],
                                     _ a: UInt32, _ b: UInt32, _ c: UInt32) {
        let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
        let face = cross(pb - pa, pc - pa)
        let vertex = normals[Int(a)] + normals[Int(b)] + normals[Int(c)]
        indices += dot(face, vertex) >= 0 ? [a, b, c] : [a, c, b]
    }

    private static func mesh(_ positions: [SIMD3<Float>], _ normals: [SIMD3<Float>], _ uvs: [SIMD2<Float>],
                             _ indices: [UInt32]) -> MeshResource? {
        guard !positions.isEmpty, !indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}
#endif
