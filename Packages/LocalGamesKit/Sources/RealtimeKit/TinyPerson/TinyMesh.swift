import Foundation
#if canImport(simd)
import simd
#endif

/// Triangles for a tiny person, being built: every vertex knows its colour and which bones it follows, and at the end
/// (`shade`) how shaded it is by what is near it. Triangles are laid along the shapes (round a sleeve, down a lock of
/// hair), not cut out of a grid, so edges stay clean with few of them.
public struct TinyMesh: Sendable {
    typealias P = SIMD3<Float>
    typealias Field = TinyField.Field
    typealias Bone = TinyPerson.Bone
    typealias Swatch = TinyPerson.Swatch

    public internal(set) var positions: [SIMD3<Float>] = []
    public internal(set) var normals: [SIMD3<Float>] = []
    /// Texture coordinates, v up (`TinyPaint`), once shaded.
    public internal(set) var uvs: [SIMD2<Float>] = []
    /// The two bones a vertex follows, and how much of it follows the first.
    public internal(set) var bones: [SIMD2<UInt8>] = []
    public internal(set) var weights: [Float] = []
    public internal(set) var indices: [UInt32] = []
    /// Each vertex's colour cell; nil in the painted face.
    var swatches: [Swatch?] = []
    /// Vertices shaded more than their surroundings say, and by how much: the grooves of knitting and combed hair.
    var grooves: [Int: Float] = [:]
    /// Vertices shaded as if at least this open: a sleeve's shoulder, inside the shirt until the arm moves it out.
    var opens: [Int: Float] = [:]

    public var triangles: Int { indices.count / 3 }

    /// Which bones what is being added follows, from a point of it.
    struct Bind {
        var a: Bone, b: Bone
        var share: (P) -> Float
        static func to(_ a: Bone) -> Bind { Bind(a: a, b: a, share: { _ in 1 }) }
    }

    @discardableResult
    mutating func vertex(_ p: P, _ n: P, _ swatch: Swatch?, _ bind: Bind) -> UInt32 {
        positions.append(p)
        normals.append(n)
        swatches.append(swatch)
        bones.append([UInt8(bind.a.rawValue), UInt8(bind.b.rawValue)])
        weights.append(min(max(bind.share(p), 0), 1))
        return UInt32(positions.count - 1)
    }

    /// A triangle, turned to face the way its corners' normals do; none when two corners meet.
    mutating func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
        let n = simd_cross(pb - pa, pc - pa)
        guard simd_length_squared(n) > 1e-12 else { return }
        let out = normals[Int(a)] + normals[Int(b)] + normals[Int(c)]
        indices += simd_dot(n, out) >= 0 ? [a, b, c] : [a, c, b]
    }

    /// Turns every triangle to face the way its corners' normals do, after normals were changed by hand.
    mutating func face() {
        let old = indices
        indices.removeAll(keepingCapacity: true)
        for t in stride(from: 0, to: old.count, by: 3) { triangle(old[t], old[t + 1], old[t + 2]) }
    }

    /// Joins two rows of `count` vertices starting at `a` and `b` (`closed`: each row runs all the way round).
    mutating func strip(_ a: UInt32, _ b: UInt32, count: Int, closed: Bool) {
        for i in 0..<(closed ? count : count - 1) {
            let j = UInt32((i + 1) % count), i = UInt32(i)
            triangle(a + i, a + j, b + i)
            triangle(a + j, b + j, b + i)
        }
    }

    mutating func fan(_ tip: UInt32, _ row: UInt32, count: Int, closed: Bool) {
        for i in 0..<(closed ? count : count - 1) { triangle(tip, row + UInt32(i), row + UInt32((i + 1) % count)) }
    }

    // MARK: Shapes

    /// A cross-section: its middle, its two directions with the half-size along each, and how much further out than that
    /// the surface may be found (a blend's bulge).
    struct Ring {
        var c: P, u: P, v: P
        var r: SIMD2<Float>
        var grow: Float = 0.12
    }

    /// A skin over `rings`. With a `field`, every point is moved in or out to the field's surface, and takes its normal
    /// from `shading` (or the field), so what blends with something else shades as one with it.
    mutating func loft(_ rings: [Ring], sides: Int, _ swatch: Swatch, _ bind: Bind, field: Field? = nil,
                       shading: Field? = nil, capStart: Bool = false, capEnd: Bool = false) {
        var rows: [UInt32] = []
        let along = rings.count > 1 ? rings[rings.count - 1].c - rings[0].c : P(0, 1, 0)
        for (k, ring) in rings.enumerated() {
            rows.append(UInt32(positions.count))
            for i in 0..<sides {
                let a = Float(i) / Float(sides) * 2 * .pi, x = cos(a), y = sin(a)
                let out = ring.u * (x * ring.r.x) + ring.v * (y * ring.r.y)
                let size = max(simd_length(out), 1e-5), dir = out / size
                if let field {
                    let t = TinyField.reach(field, from: ring.c, along: dir, most: size + ring.grow)
                    let p = ring.c + dir * (t == 0 ? size : t)
                    vertex(p, TinyField.normal(shading ?? field, p), swatch, bind)
                } else {
                    // An elliptical section's own normal, leaning with how the rings grow.
                    var n = simd_normalize(ring.u * (x / max(ring.r.x, 1e-4)) + ring.v * (y / max(ring.r.y, 1e-4)))
                    let p = rings[max(k - 1, 0)], q = rings[min(k + 1, rings.count - 1)]
                    let run = simd_length(q.c - p.c)
                    if run > 1e-5 {
                        let slope = ((q.r.x - p.r.x) * x * x + (q.r.y - p.r.y) * y * y) / run
                        n = simd_normalize(n - (q.c - p.c) / run * slope)
                    }
                    vertex(ring.c + out, n, swatch, bind)
                }
            }
        }
        for k in 0..<(rows.count - 1) { strip(rows[k], rows[k + 1], count: sides, closed: true) }
        let ahead = simd_length(along) > 1e-6 ? simd_normalize(along) : P(0, 1, 0)
        if capStart { cap(rings[0], rows[0], sides, -ahead, swatch, bind, field) }
        if capEnd { cap(rings[rings.count - 1], rows[rows.count - 1], sides, ahead, swatch, bind, field) }
    }

    private mutating func cap(_ ring: Ring, _ row: UInt32, _ sides: Int, _ out: P, _ swatch: Swatch, _ bind: Bind, _ field: Field?) {
        let t = field.map { TinyField.reach($0, from: ring.c, along: out, most: max(ring.r.x, ring.r.y) + ring.grow) }
            ?? min(ring.r.x, ring.r.y) * 0.5
        fan(vertex(ring.c + out * t, out, swatch, bind), row, count: sides, closed: true)
    }

    /// An ellipsoid of half-sizes `r` turned by `turn`.
    mutating func ball(_ c: P, _ r: P, turn: Quat = .identity, sides: Int, _ swatch: Swatch?, _ bind: Bind) {
        let stacks = max(sides / 2, 3)
        let place = { (d: P) in (c + turn.act(d * r), simd_normalize(turn.act(d / r))) }
        let top = place([0, 1, 0]), foot = place([0, -1, 0])
        let first = vertex(top.0, top.1, swatch, bind)
        var last: UInt32?
        for k in 1..<stacks {
            let t = Float(k) / Float(stacks) * .pi, row = UInt32(positions.count)
            for i in 0..<sides {
                let a = Float(i) / Float(sides) * 2 * .pi
                let q = place([sin(t) * cos(a), cos(t), sin(t) * sin(a)])
                vertex(q.0, q.1, swatch, bind)
            }
            if let last { strip(last, row, count: sides, closed: true) } else { fan(first, row, count: sides, closed: true) }
            last = row
        }
        if let last { fan(vertex(foot.0, foot.1, swatch, bind), last, count: sides, closed: true) }
    }

    /// A tube along a closed or open line of points: `tube` its half-sizes along the line's `out` (away from what it lies
    /// on) and across it. With `ribs`, every other point stands that far out and the ones between are grooves: knitting.
    mutating func cord(_ points: [P], out: [P], tube: SIMD2<Float>, sides: Int, closed: Bool, ribs: Float = 0,
                       _ swatch: Swatch, _ bind: Bind) {
        let n = points.count
        var rows: [UInt32] = []
        for i in 0..<n {
            let before = closed ? points[(i + n - 1) % n] : points[max(i - 1, 0)]
            let after = closed ? points[(i + 1) % n] : points[min(i + 1, n - 1)]
            let along = simd_normalize(after - before)
            let up = simd_normalize(out[i] - along * simd_dot(out[i], along)), side = simd_cross(along, up)
            rows.append(UInt32(positions.count))
            for k in 0..<sides {
                let a = Float(k) / Float(sides) * 2 * .pi
                if ribs > 0, i % 2 == 1 { grooves[positions.count] = 0.5 }
                vertex(points[i] + up * (cos(a) * (tube.x + (i % 2 == 0 ? ribs : -ribs))) + side * (sin(a) * tube.y),
                       simd_normalize(up * (cos(a) / tube.x) + side * (sin(a) / tube.y)), swatch, bind)
            }
        }
        for i in 0..<(closed ? n : n - 1) { strip(rows[i], rows[(i + 1) % n], count: sides, closed: true) }
    }

    /// A lock of hair: a tapering strand along `points`, `sizes` wide and thick at each, lying with its flat side on what
    /// it covers (`out`: the way off it). Pointed or rounded at its ends by the sizes there.
    mutating func strand(_ points: [P], out: [P], sizes: [SIMD2<Float>], sides: Int, _ swatch: Swatch, _ bind: Bind) {
        var rings: [Ring] = []
        for i in points.indices {
            let along = simd_normalize(points[min(i + 1, points.count - 1)] - points[max(i - 1, 0)])
            var up = out[i] - along * simd_dot(out[i], along)
            up = simd_length(up) > 1e-3 ? simd_normalize(up) : simd_normalize(simd_cross(along, [0, 0, 1]))
            rings.append(Ring(c: points[i], u: simd_cross(along, up), v: up, r: sizes[i]))
        }
        loft(rings, sides: sides, swatch, bind, capStart: true, capEnd: true)
    }

    // MARK: Finishing

    /// Works out every vertex's texture coordinates: its colour's cell, at the height in it that is as dark as the vertex
    /// is shaded by `everything` round it (`TinyPaint.shade`), or the painted face.
    mutating func shade(by everything: Field, face: (P) -> SIMD2<Float>) {
        uvs = positions.indices.map { i in
            guard let swatch = swatches[i] else { return face(positions[i]) }
            let light = max(Self.light(at: positions[i], normal: normals[i], in: everything), opens[i] ?? 0)
            return TinyPaint.cell(swatch, light: light * (1 - (grooves[i] ?? 0)))
        }
    }

    /// How open to the light a point is, 0 (tucked in a corner) to 1: how much sooner than it should the way straight out
    /// from it runs into something.
    static func light(at p: P, normal n: P, in f: Field) -> Float {
        var dark: Float = 0, weight: Float = 0, w: Float = 1
        // Furthest first: where nothing is near, one look is enough.
        for reach in [Float(0.5), 0.24, 0.10] {
            let far = f(p + n * reach)
            if weight == 0, far > reach * 0.98 { return 1 }
            dark += w * min(max((reach - far) / reach, 0), 1)
            weight += w
            w /= 0.75
        }
        return min(max(1 - dark / weight * 0.95, 0), 1)
    }

    /// Adds `other`'s triangles to this mesh.
    mutating func add(_ other: TinyMesh) {
        let base = UInt32(positions.count)
        for (i, dark) in other.grooves { grooves[i + Int(base)] = dark }
        for (i, open) in other.opens { opens[i + Int(base)] = open }
        positions += other.positions
        normals += other.normals
        uvs += other.uvs
        bones += other.bones
        weights += other.weights
        swatches += other.swatches
        indices += other.indices.map { $0 + base }
    }
}
