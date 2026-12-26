#if os(iOS)
import RealityKit
import simd

/// Geometry built in code and merged, so many small parts that share a material draw as one mesh (one entity, one
/// draw call) instead of one entity each: the karts' chassis and bodies, the toy track's kerbs, rails and joint
/// clips, the crumbs on the verge, rows of spice jars. Shapes are generated here from plain maths (the same
/// primitives the kit uses: rounded boxes, cylinders, spheres, cones, tori, lathes and tubes), placed with a
/// translation, rotation and scale, and appended to one buffer.
///
/// Winding is never a worry: every triangle is turned to face the way its vertex normals point, so a shape built
/// in any order, or mirrored, still faces out. Degenerate triangles are dropped.
///
/// Build once (per circuit, per board, or per kart build and colour), never in the frame loop.
public struct KitchenGeometry {
    public private(set) var positions: [SIMD3<Float>] = []
    public private(set) var normals: [SIMD3<Float>] = []
    public private(set) var uvs: [SIMD2<Float>] = []
    public private(set) var indices: [UInt32] = []

    public init() {}

    public var isEmpty: Bool { indices.isEmpty }
    public var vertexCount: Int { positions.count }

    /// Where a shape goes: scaled, then turned, then moved.
    public struct Place {
        public var at: SIMD3<Float> = .zero
        public var turn: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0])
        public var scale: SIMD3<Float> = [1, 1, 1]

        public init(at: SIMD3<Float> = .zero, turn: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0]),
             scale: SIMD3<Float> = [1, 1, 1]) {
            self.at = at
            self.turn = turn
            self.scale = scale
        }
    }

    // MARK: Appending

    /// Appends raw vertices and triangles (indices into `p`), placed by `place`.
    public mutating func append(_ p: [SIMD3<Float>], _ n: [SIMD3<Float>], _ uv: [SIMD2<Float>], _ tris: [UInt32],
                         place: Place = Place()) {
        guard !p.isEmpty, p.count == n.count, p.count == uv.count else { return }
        let base = UInt32(positions.count)
        let inverse = SIMD3<Float>(1 / max(abs(place.scale.x), 1e-6) * (place.scale.x < 0 ? -1 : 1),
                                   1 / max(abs(place.scale.y), 1e-6) * (place.scale.y < 0 ? -1 : 1),
                                   1 / max(abs(place.scale.z), 1e-6) * (place.scale.z < 0 ? -1 : 1))
        positions.reserveCapacity(positions.count + p.count)
        for k in p.indices {
            positions.append(place.turn.act(p[k] * place.scale) + place.at)
            // Normals take the inverse scale (the inverse transpose of a diagonal scale), then the turn.
            let nn = place.turn.act(n[k] * inverse)
            let length = simd_length(nn)
            normals.append(length > 1e-6 ? nn / length : SIMD3<Float>(0, 1, 0))
            uvs.append(uv[k])
        }
        var t = 0
        while t + 2 < tris.count {
            let a = base + tris[t], b = base + tris[t + 1], c = base + tris[t + 2]
            t += 3
            let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
            let face = cross(pb - pa, pc - pa)
            guard simd_length_squared(face) > 1e-14 else { continue }
            let vertex = normals[Int(a)] + normals[Int(b)] + normals[Int(c)]
            if dot(face, vertex) >= 0 { indices += [a, b, c] } else { indices += [a, c, b] }
        }
    }

    /// Appends another geometry as it is (already placed).
    public mutating func append(_ other: KitchenGeometry) {
        guard !other.isEmpty else { return }
        let base = UInt32(positions.count)
        positions += other.positions
        normals += other.normals
        uvs += other.uvs
        indices += other.indices.map { $0 + base }
    }

    /// Appends one quad (a b c d going round), its normal `normal`.
    public mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
                       normal: SIMD3<Float>, uv: (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>, SIMD2<Float>) =
                           ([0, 0], [1, 0], [1, 1], [0, 1])) {
        append([a, b, c, d], [normal, normal, normal, normal], [uv.0, uv.1, uv.2, uv.3], [0, 1, 2, 0, 2, 3])
    }

    // MARK: Shapes

    /// A box `size` across, centred, its edges rounded by `corner` (0 for sharp), `segments` per rounded quarter.
    public mutating func box(_ size: SIMD3<Float>, corner: Float = 0, segments: Int = 3, place: Place = Place()) {
        let h = size / 2
        let r = min(max(corner, 0), min(h.x, min(h.y, h.z)))
        guard r > 1e-4 else {
            sharpBox(h, place: place)
            return
        }
        // A sphere of radius r cut into octants, each pushed out to its corner of the inner core box; the strips
        // between octants are the flat faces (the octant seams are doubled so each side keeps its own offset).
        let q = max(1, segments)
        let core = h - SIMD3<Float>(repeating: r)
        let cols = 4 * (q + 1), rows = 2 * (q + 1)
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        p.reserveCapacity(cols * rows)
        for row in 0..<rows {
            let upper = row <= q
            let lat: Float = upper ? (.pi / 2) * (1 - Float(row) / Float(q))
                : -(.pi / 2) * Float(row - (q + 1)) / Float(q)
            let sy: Float = upper ? 1 : -1
            for col in 0..<cols {
                let quarter = col / (q + 1), j = col % (q + 1)
                let lon = (Float(quarter) + Float(j) / Float(q)) * .pi / 2
                let sx: Float = (quarter == 0 || quarter == 3) ? 1 : -1
                let sz: Float = quarter < 2 ? 1 : -1
                let d = SIMD3<Float>(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
                p.append(d * r + SIMD3<Float>(sx * core.x, sy * core.y, sz * core.z))
                n.append(d)
                uv.append([Float(col) / Float(cols - 1), Float(row) / Float(rows - 1)])
            }
        }
        var tris: [UInt32] = []
        for row in 0..<(rows - 1) {
            for col in 0..<cols {
                let c2 = (col + 1) % cols
                let a = UInt32(row * cols + col), b = UInt32(row * cols + c2)
                let c = UInt32((row + 1) * cols + col), d = UInt32((row + 1) * cols + c2)
                tris += [a, c, b, b, c, d]
            }
        }
        // The flat top and bottom: the four pole points of each.
        for row in [0, rows - 1] {
            let corners = (0..<4).map { UInt32(row * cols + $0 * (q + 1)) }
            tris += [corners[0], corners[1], corners[2], corners[0], corners[2], corners[3]]
        }
        append(p, n, uv, tris, place: place)
    }

    private mutating func sharpBox(_ h: SIMD3<Float>, place: Place) {
        let faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            ([1, 0, 0], [0, 1, 0], [0, 0, 1]), ([-1, 0, 0], [0, 1, 0], [0, 0, 1]),
            ([0, 1, 0], [1, 0, 0], [0, 0, 1]), ([0, -1, 0], [1, 0, 0], [0, 0, 1]),
            ([0, 0, 1], [1, 0, 0], [0, 1, 0]), ([0, 0, -1], [1, 0, 0], [0, 1, 0]),
        ]
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], tris: [UInt32] = []
        for (normal, u, v) in faces {
            let c = normal * h, du = u * h, dv = v * h
            let base = UInt32(p.count)
            p += [c - du - dv, c + du - dv, c + du + dv, c - du + dv]
            n += [normal, normal, normal, normal]
            uv += [[0, 0], [1, 0], [1, 1], [0, 1]]
            tris += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        append(p, n, uv, tris, place: place)
    }

    /// A cylinder along +Y, centred, with caps (or open with `caps: false`).
    public mutating func cylinder(radius: Float, height: Float, segments: Int = 16, caps: Bool = true,
                           place: Place = Place()) {
        let seg = max(3, segments)
        let hh = height / 2
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], tris: [UInt32] = []
        for j in 0...seg {
            let a = Float(j) / Float(seg) * 2 * .pi
            let d = SIMD3<Float>(cos(a), 0, sin(a))
            p += [d * radius + [0, -hh, 0], d * radius + [0, hh, 0]]
            n += [d, d]
            uv += [[Float(j) / Float(seg), 0], [Float(j) / Float(seg), 1]]
        }
        for j in 0..<seg {
            let a = UInt32(j * 2)
            tris += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
        }
        if caps {
            for (y, normal) in [(hh, SIMD3<Float>(0, 1, 0)), (-hh, SIMD3<Float>(0, -1, 0))] {
                let centre = UInt32(p.count)
                p.append([0, y, 0]); n.append(normal); uv.append([0.5, 0.5])
                for j in 0...seg {
                    let a = Float(j) / Float(seg) * 2 * .pi
                    p.append([cos(a) * radius, y, sin(a) * radius]); n.append(normal)
                    uv.append([0.5 + cos(a) * 0.5, 0.5 + sin(a) * 0.5])
                }
                for j in 0..<UInt32(seg) { tris += [centre, centre + 1 + j, centre + 2 + j] }
            }
        }
        append(p, n, uv, tris, place: place)
    }

    /// A cone along +Y, centred (apex at +height / 2), with its base closed.
    public mutating func cone(radius: Float, height: Float, segments: Int = 16, place: Place = Place()) {
        let seg = max(3, segments)
        let hh = height / 2
        let slope = simd_normalize(SIMD2<Float>(height, radius))   // (radial, up) of the side's normal
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], tris: [UInt32] = []
        for j in 0...seg {
            let a = Float(j) / Float(seg) * 2 * .pi
            let normal = SIMD3<Float>(cos(a) * slope.x, slope.y, sin(a) * slope.x)
            p += [[cos(a) * radius, -hh, sin(a) * radius], [0, hh, 0]]
            n += [normal, normal]
            uv += [[Float(j) / Float(seg), 0], [Float(j) / Float(seg), 1]]
        }
        for j in 0..<seg {
            let a = UInt32(j * 2)
            tris += [a, a + 2, a + 1]
        }
        let centre = UInt32(p.count)
        p.append([0, -hh, 0]); n.append([0, -1, 0]); uv.append([0.5, 0.5])
        for j in 0...seg {
            let a = Float(j) / Float(seg) * 2 * .pi
            p.append([cos(a) * radius, -hh, sin(a) * radius]); n.append([0, -1, 0]); uv.append([0.5, 0.5])
        }
        for j in 0..<UInt32(seg) { tris += [centre, centre + 1 + j, centre + 2 + j] }
        append(p, n, uv, tris, place: place)
    }

    /// A sphere (an ellipsoid with a non-uniform `place.scale`).
    public mutating func sphere(radius: Float, segments: Int = 16, rings: Int = 10, place: Place = Place()) {
        let seg = max(3, segments), rg = max(2, rings)
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], tris: [UInt32] = []
        for i in 0...rg {
            let lat = .pi / 2 - Float(i) / Float(rg) * .pi
            for j in 0...seg {
                let lon = Float(j) / Float(seg) * 2 * .pi
                let d = SIMD3<Float>(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
                p.append(d * radius); n.append(d); uv.append([Float(j) / Float(seg), Float(i) / Float(rg)])
            }
        }
        let cols = UInt32(seg + 1)
        for i in 0..<UInt32(rg) {
            for j in 0..<UInt32(seg) {
                let a = i * cols + j, b = a + 1, c = a + cols, d = c + 1
                tris += [a, c, b, b, c, d]
            }
        }
        append(p, n, uv, tris, place: place)
    }

    /// A torus segment in the XY plane, centred on the origin, sweeping `sweep` radians centred on +X (like
    /// `KitchenMeshes.torus`).
    public mutating func torus(major: Float, minor: Float, sweep: Float = 2 * .pi, segments: Int = 16, sides: Int = 8,
                        place: Place = Place()) {
        let seg = max(2, segments), sd = max(3, sides)
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], tris: [UInt32] = []
        for i in 0...seg {
            let u = -sweep / 2 + sweep * Float(i) / Float(seg)
            let centre = SIMD3<Float>(major * cos(u), major * sin(u), 0)
            for k in 0...sd {
                let v = Float(k) / Float(sd) * 2 * .pi
                let normal = SIMD3<Float>(cos(v) * cos(u), cos(v) * sin(u), sin(v))
                p.append(centre + normal * minor); n.append(normal)
                uv.append([Float(i) / Float(seg), Float(k) / Float(sd)])
            }
        }
        let cols = UInt32(sd + 1)
        for i in 0..<UInt32(seg) {
            for k in 0..<UInt32(sd) {
                let a = i * cols + k, b = a + 1, c = a + cols, d = c + 1
                tris += [a, c, b, b, c, d]
            }
        }
        append(p, n, uv, tris, place: place)
    }

    /// A surface of revolution round +Y from (radius, height) points, like `KitchenMeshes.lathe` (repeat a point
    /// for a hard edge there).
    public mutating func lathe(_ profile: [SIMD2<Float>], segments: Int = 24, place: Place = Place()) {
        let count = profile.count
        let seg = max(3, segments)
        guard count >= 2 else { return }
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], tris: [UInt32] = []
        for i in 0..<count {
            let t = Self.profileTangent(profile, i)
            var nn = SIMD2<Float>(t.y, -t.x)
            let length = simd_length(nn)
            nn = length > 1e-6 ? nn / length : SIMD2<Float>(1, 0)
            for j in 0...seg {
                let a = Float(j) / Float(seg) * 2 * .pi
                p.append([profile[i].x * cos(a), profile[i].y, profile[i].x * sin(a)])
                n.append([nn.x * cos(a), nn.y, nn.x * sin(a)])
                uv.append([Float(j) / Float(seg), Float(i) / Float(count - 1)])
            }
        }
        let cols = UInt32(seg + 1)
        for i in 0..<(count - 1) where profile[i] != profile[i + 1] {
            for j in 0..<UInt32(seg) {
                let a = UInt32(i) * cols + j, b = a + 1, c = a + cols, d = c + 1
                tris += [a, c, b, b, c, d]
            }
        }
        append(p, n, uv, tris, place: place)
    }

    /// A round tube of `radius` along `path` (open ends), for wires, handles and arms. Each ring is square to the
    /// path, oriented from a fixed reference axis, so keep a path out of line with `reference`.
    public mutating func tube(_ path: [SIMD3<Float>], radius: Float, sides: Int = 8, reference: SIMD3<Float> = [1, 0, 0],
                       place: Place = Place()) {
        let m = path.count
        guard m >= 2 else { return }
        let sd = max(3, sides)
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], tris: [UInt32] = []
        for i in 0..<m {
            let ahead = path[min(i + 1, m - 1)] - path[max(i - 1, 0)]
            let t = simd_length(ahead) > 1e-6 ? simd_normalize(ahead) : SIMD3<Float>(0, 1, 0)
            var side = cross(t, reference)
            if simd_length(side) < 1e-4 { side = cross(t, [0, 0, 1]) }
            let e1 = simd_normalize(side), e2 = simd_normalize(cross(t, e1))
            for k in 0...sd {
                let v = Float(k) / Float(sd) * 2 * .pi
                let d = e1 * cos(v) + e2 * sin(v)
                p.append(path[i] + d * radius); n.append(d); uv.append([Float(i) / Float(m - 1), Float(k) / Float(sd)])
            }
        }
        let cols = UInt32(sd + 1)
        for i in 0..<UInt32(m - 1) {
            for k in 0..<UInt32(sd) {
                let a = i * cols + k, b = a + 1, c = a + cols, d = c + 1
                tris += [a, c, b, b, c, d]
            }
        }
        append(p, n, uv, tris, place: place)
    }

    /// A flat plate `height` thick standing on y = 0 with this outline (x, z points, going round, every corner in
    /// sight of the outline's middle): arrows, labels, slices.
    public mutating func plate(_ outline: [SIMD2<Float>], height: Float, place: Place = Place()) {
        let count = outline.count
        guard count >= 3 else { return }
        let middle = outline.reduce(SIMD2<Float>(0, 0), +) / Float(count)
        for (y, up) in [(height, Float(1)), (Float(0), Float(-1))] {
            var p: [SIMD3<Float>] = [[middle.x, y, middle.y]], uv: [SIMD2<Float>] = [[0.5, 0.5]], tris: [UInt32] = []
            for (k, c) in outline.enumerated() {
                p.append([c.x, y, c.y])
                uv.append([0, 0])
                tris += [0, UInt32(k + 1), UInt32((k + 1) % count + 1)]
            }
            append(p, Array(repeating: SIMD3<Float>(0, up, 0), count: p.count), uv, tris, place: place)
        }
        for k in 0..<count {
            let a = outline[k], b = outline[(k + 1) % count]
            var out = SIMD2<Float>(b.y - a.y, a.x - b.x)
            let length = simd_length(out)
            guard length > 1e-6 else { continue }
            out /= length
            if simd_dot(out, (a + b) / 2 - middle) < 0 { out = -out }
            append([[a.x, 0, a.y], [b.x, 0, b.y], [b.x, height, b.y], [a.x, height, a.y]],
                   Array(repeating: SIMD3<Float>(out.x, 0, out.y), count: 4), [[0, 0], [1, 0], [1, 1], [0, 1]],
                   [0, 1, 2, 0, 2, 3], place: place)
        }
    }

    /// A strip of cloth `width` across and `thickness` thick laid along `path`, its edges running along `across`
    /// (a unit vector square to the path): a towel hanging over an edge. Texture u runs across it and v along it, one
    /// repeat every `uvSize`.
    public mutating func ribbon(_ path: [SIMD3<Float>], across: SIMD3<Float>, width: Float, thickness: Float,
                                uvSize: Float, place: Place = Place()) {
        let m = path.count
        guard m >= 2 else { return }
        var along: [Float] = [0]
        for i in 1..<m { along.append(along[i - 1] + simd_length(path[i] - path[i - 1])) }
        for side in [Float(1), -1] {
            var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], tris: [UInt32] = []
            for i in 0..<m {
                let t = simd_normalize(path[min(i + 1, m - 1)] - path[max(i - 1, 0)])
                let up = simd_normalize(cross(across, t)) * side
                for x in [Float(-1), 1] {
                    p.append(path[i] + across * (x * width / 2) + up * (thickness / 2))
                    n.append(up)
                    uv.append([x * width / 2 / uvSize, along[i] / uvSize])
                }
            }
            for i in 0..<UInt32(m - 1) { tris += [i * 2, i * 2 + 1, i * 2 + 2, i * 2 + 1, i * 2 + 3, i * 2 + 2] }
            append(p, n, uv, tris, place: place)
        }
    }

    private static func profileTangent(_ p: [SIMD2<Float>], _ i: Int) -> SIMD2<Float> {
        let n = p.count
        if i == 0 { return p[1] - p[0] }
        if i == n - 1 { return p[n - 1] - p[n - 2] }
        if p[i + 1] == p[i] { return p[i] - p[i - 1] }
        if p[i - 1] == p[i] { return p[i + 1] - p[i] }
        return p[i + 1] - p[i - 1]
    }

    // MARK: Output

    /// The merged mesh, or nil when nothing was added.
    public func resource() -> MeshResource? {
        guard !indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

/// Geometry sorted by material: add parts under a material key, then get one entity per material (a single draw
/// call each), all under one parent.
///
///     var batch = KitchenBatch()
///     batch.add("steel", KitchenMaterial.steel) { $0.cylinder(radius: 1, height: 9) }
///     parent.addChild(batch.entity(name: "rails"))
@MainActor
public struct KitchenBatch {
    private var order: [String] = []
    private var parts: [String: (material: any RealityKit.Material, geometry: KitchenGeometry)] = [:]

    public init() {}

    public var isEmpty: Bool { parts.values.allSatisfy { $0.geometry.isEmpty } }

    /// Adds to the geometry drawn with `material` (the first material given for `key` is the one used).
    public mutating func add(_ key: String, _ material: @autoclosure () -> any RealityKit.Material,
                      _ build: (inout KitchenGeometry) -> Void) {
        if parts[key] == nil {
            order.append(key)
            parts[key] = (material(), KitchenGeometry())
        }
        build(&parts[key]!.geometry)
    }

    /// One model entity per material that has any geometry, under one parent named `name`. Casts no shadow
    /// unless `shadows`.
    public func entity(name: String = "", shadows: Bool = false) -> Entity {
        let root = Entity()
        root.name = name
        for key in order {
            guard let part = parts[key], let mesh = part.geometry.resource() else { continue }
            let model = ModelEntity(mesh: mesh, materials: [part.material])
            model.name = key
            root.addChild(model)
        }
        KitchenProps.castsShadows(root, shadows)
        return root
    }

    /// Visits every material's geometry in the order they were first added.
    public func forEachPart(_ body: (String, any RealityKit.Material, KitchenGeometry) -> Void) {
        for key in order {
            guard let part = parts[key] else { continue }
            body(key, part.material, part.geometry)
        }
    }

    /// Model entities straight into `parent` (no extra parent entity).
    public func add(to parent: Entity) {
        for key in order {
            guard let part = parts[key], let mesh = part.geometry.resource() else { continue }
            let model = ModelEntity(mesh: mesh, materials: [part.material])
            model.name = key
            parent.addChild(model)
        }
    }
}
#endif
