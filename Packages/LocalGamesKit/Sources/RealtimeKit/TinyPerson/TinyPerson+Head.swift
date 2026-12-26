import Foundation
import GameCore
#if canImport(simd)
import simd
#endif

/// The head and everything on it, in the head bone's frame (the neck at the origin): skin, ears and nose, the hair
/// (`TinyPerson+Hair`), hats, glasses and the other extras. The front half of the skin is painted with the face
/// (`TinyPaint`); the rest are colour cells.
extension TinyPerson {

    /// A head being built: its skin, and what has been put on it so far, which the rest is shaded by.
    struct HeadBuilder {
        typealias P = SIMD3<Float>
        typealias F = TinyField
        let person: Person
        let detail: Detail
        /// The head's middle in the head bone's frame.
        let c: P
        var mesh = TinyMesh()
        /// What throws shade on the head: hats, the shell of the hair, its locks.
        var shapes: [TinyField.Field] = []
        /// The locks and curls among them, kept apart because there can be a few hundred: only those near a point matter.
        var strands: [Strand] = []

        /// A straight bit of a lock, or a curl: a cone with rounded ends, and the ball it fits in.
        struct Strand {
            var a: SIMD3<Float>, b: SIMD3<Float>, ra: Float, rb: Float
            var middle: SIMD3<Float>, size: Float

            init(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ ra: Float, _ rb: Float) {
                (self.a, self.b, self.ra, self.rb) = (a, b, ra, rb)
                middle = (a + b) / 2
                size = simd_distance(a, b) / 2 + max(ra, rb)
            }
        }
        /// The strands that matter in each block of the space round the head (`sortStrands`): with hundreds of them, looking
        /// at every one for every point shaded would be most of the work of building a head.
        private var near = [[Int32]](repeating: [], count: blocks * blocks * blocks)
        private static let blocks = 9
        private static let span: Float = 2.4
        private static func block(_ p: P) -> Int {
            let q = simd_clamp((p / span + 1) / 2 * Float(blocks), .zero, P(repeating: Float(blocks) - 0.01))
            return (Int(q.x) * blocks + Int(q.y)) * blocks + Int(q.z)
        }

        /// Files each strand under the blocks from which the shading can see it (it looks half a unit, `TinyMesh.light`).
        mutating func sortStrands() {
            let side = 2 * Self.span / Float(Self.blocks), corner = side * 0.87
            for (i, s) in strands.enumerated() {
                let far = s.size + 0.5 + corner
                let low = simd_clamp((s.middle - far) / side + Float(Self.blocks) / 2, .zero, P(repeating: Float(Self.blocks) - 0.01))
                let high = simd_clamp((s.middle + far) / side + Float(Self.blocks) / 2, .zero, P(repeating: Float(Self.blocks) - 0.01))
                for x in Int(low.x)...Int(high.x) {
                    for y in Int(low.y)...Int(high.y) {
                        for z in Int(low.z)...Int(high.z) {
                            let c = (P(Float(x), Float(y), Float(z)) + 0.5) * side - Self.span
                            if simd_distance(c, s.middle) < far { near[(x * Self.blocks + y) * Self.blocks + z].append(Int32(i)) }
                        }
                    }
                }
            }
        }
        let bind = TinyMesh.Bind.to(.head)

        init(_ person: Person, _ detail: Detail) {
            self.person = person
            self.detail = detail
            c = [0, headUp + person.lift, 0]
        }

        /// The skin's point and way out in the direction `theta` down from straight up and `phi` round from straight ahead
        /// to the figure's right (degrees), about the head's middle.
        func skin(_ theta: Float, _ phi: Float) -> (P, P) {
            let t = F.radians(theta), a = F.radians(phi)
            return skin(P(sin(t) * cos(a), cos(t), sin(t) * sin(a)))
        }
        func skin(_ d: P) -> (P, P) {
            let p = d * F.reach(person.skull, from: .zero, along: d, most: 3)
            return (p, F.normal(person.skull, p))
        }

        /// Everything on the head and the shoulders under it, about the head's middle.
        func everything(_ p: P) -> Float {
            var d = person.skull(p)
            for shape in shapes { d = min(d, shape(p)) }
            for i in near[Self.block(p)] {
                let s = strands[Int(i)], gap = p - s.middle, far = s.size + max(d, 0)
                if simd_dot(gap, gap) < far * far { d = min(d, F.cone(p, s.a, s.b, s.ra, s.rb)) }
            }
            return min(d, F.ellipsoid(p, [0, -headUp - person.lift - 0.62, 0], [0.62, 0.52, 0.95]))
        }
    }

    /// The head of `person`, and the shading of its painted face (`TinyPaint.face`).
    static func head(_ person: Person, _ detail: Detail) -> (mesh: TinyMesh, light: TinyPaint.FaceLight) {
        var h = HeadBuilder(person, detail)
        h.addSkin()
        h.addHair()
        h.addHat()
        h.addExtra()
        h.addBeard()
        h.sortStrands()
        let done = h
        h.mesh.shade(by: done.everything, face: { TinyPaint.face($0) })
        let light = TinyPaint.FaceLight { across, up in
            // The skin seen from straight ahead at this place in the face's square.
            let from = P(1.6, up, across)
            var t: Float = 0
            for _ in 0..<40 {
                let v = person.skull(from - P(t, 0, 0))
                if v < 0.002 { break }
                t += v
                if t > 1.6 { return 1 }
            }
            let p = from - P(t, 0, 0)
            return TinyMesh.light(at: p, normal: F.normal(person.skull, p), in: done.everything)
        }
        for i in h.mesh.positions.indices { h.mesh.positions[i] += h.c }
        return (h.mesh, light)
    }

    /// The painted face on `head`: the eyes' middles across and up, the mouth's height.
    static func faceLayout(_ head: Int) -> (eye: SIMD2<Float>, mouth: Float) {
        (eye: [0.43 * ([1, 1.02, 0.94, 1.10] as [Float])[min(max(head, 0), 3)], -0.10], mouth: -0.545)
    }
}

extension TinyPerson.HeadBuilder {

    mutating func addSkin() {
        let round = detail(40, 24), down = detail(26, 15), half = round / 2
        for front in [true, false] {
            var last: UInt32?
            for k in 0...down {
                let theta = Float(k) / Float(down) * 180, row = UInt32(mesh.positions.count)
                for i in 0...half {
                    let phi = (front ? -90 : 90) + Float(i) / Float(half) * 180
                    let q = skin(theta, phi)
                    mesh.vertex(q.0, q.1, front ? nil : .skin, bind)
                }
                if let last { mesh.strip(last, row, count: half + 1, closed: false) }
                last = row
            }
        }
        // The nose, sampling the blush painted under it.
        let n = skin(simd_normalize(P(1, -0.25, 0)))
        mesh.ball(n.0 + P(-0.01, 0, 0), [0.105, 0.09, 0.12], sides: detail(14, 8), nil, bind)
        guard !hidesEars else { return }
        let H = person.headHalf
        for s in [Float(-1), 1] {
            let turn = Quat(angle: s * 0.35, axis: [0, 1, 0])
            mesh.ball([-0.05, -0.14, s * (H.z + 0.02)], [0.16, 0.23, 0.12], turn: turn, sides: detail(16, 9), .skin, bind)
        }
    }

    /// Whether the hair covers the ears.
    var hidesEars: Bool { person.look.hair == 3 && [0, 3].contains(person.look.cutIndex) }

    // MARK: Hats

    /// The line a hat's edge follows: its height above the head's middle, dipping toward the back.
    func brimLine(_ p: SIMD3<Float>, front: Float, dip: Float) -> Float { front - dip * min(max(-p.x, -0.2), 1.2) }

    mutating func addHat() {
        let H = person.headHalf, tall = max(H.y - 1.10, 0)
        switch person.hat {
        case .teamCap: cap(.shirt, .trim)
        case .cap: cap(.hat, .hatTrim)
        case .beanie:
            let r = P(H.x + 0.21, 1.17 + tall, H.z + 0.19), middle = P(-0.05, 0.40, 0)
            shapes.append { p in F.meet(F.ellipsoid(p, middle, r), 0.44 - p.y, 0.05) }
            let sides = detail(56, 24), up = detail(9, 6)
            var last: UInt32?
            for k in 0..<up {
                let t = Float(k) / Float(up) * .pi / 2, row = UInt32(mesh.positions.count)
                for i in 0..<sides {
                    let a = Float(i) / Float(sides) * 2 * .pi, d = P(cos(t) * cos(a), sin(t), cos(t) * sin(a))
                    // Knitted in ribs that run up to the bobble.
                    let rib = detail == .close ? 1 + 0.010 * (i % 2 == 0 ? 1 : -1) * cos(t) : 1
                    if detail == .close, i % 2 == 1 { mesh.grooves[mesh.positions.count] = 0.34 * cos(t) }
                    mesh.vertex(middle + d * r * rib, simd_normalize(d / r), .hat, bind)
                }
                if let last { mesh.strip(last, row, count: sides, closed: true) }
                last = row
            }
            let crown = middle + P(0, r.y, 0)
            if let last { mesh.fan(mesh.vertex(crown, [0, 1, 0], .hat, bind), last, count: sides, closed: true) }
            // The turned-up edge, over the brow and lower at the back.
            let fold = detail(76, 26)
            let points = (0..<fold).map { i -> (P, P) in
                let a = Float(i) / Float(fold) * 2 * .pi, out = P(cos(a), 0, sin(a))
                return (P(-0.03 + cos(a) * (H.x + 0.21), 0.50 + 0.10 * cos(a), sin(a) * (H.z + 0.19)), out)
            }
            mesh.cord(points.map(\.0), out: points.map(\.1), tube: [0.115, 0.20], sides: detail(10, 7), closed: true,
                      ribs: detail == .close ? 0.016 : 0, .hatTrim, bind)
            line(points.map(\.0), .hatTrim)
            shapes.append { p in
                let a = atan2(p.z, p.x)
                let q = P(-0.03 + cos(a) * (H.x + 0.21), 0.50 + 0.10 * cos(a), sin(a) * (H.z + 0.19))
                return simd_distance(p, q) - 0.15
            }
            mesh.ball(crown + P(0, 0.20, 0), P(repeating: 0.255), sides: detail(16, 9), .hatTrim, bind)
        case .crown:
            let n = detail(40, 20), base: Float = 0.80 + tall
            var rows: [UInt32] = []
            for (out, high) in [(Float(0), false), (0, true), (-0.055, true), (-0.055, false)] {
                rows.append(UInt32(mesh.positions.count))
                for i in 0..<n {
                    let a = Float(i) / Float(n) * 2 * .pi, d = P(cos(a), 0, sin(a))
                    let point = abs(Float(i % (n / 5)) / Float(n / 5) - 0.5) * 2   // 1 at a tip, 0 between
                    let r = SIMD2(H.x, H.z) * 0.74 + out + (high ? 0.07 : 0)
                    mesh.vertex([cos(a) * r.x, base + (high ? 0.20 + 0.34 * point : 0), sin(a) * r.y],
                                out < 0 ? -d : d, .gold, bind)
                }
            }
            for k in 0..<3 { mesh.strip(rows[k], rows[k + 1], count: n, closed: true) }
            for i in 0..<5 {
                let a = Float(i) / 5 * 2 * .pi
                mesh.ball([cos(a) * (H.x * 0.74 + 0.07), base + 0.58, sin(a) * (H.z * 0.74 + 0.07)], P(repeating: 0.075),
                          sides: detail(10, 6), .gold, bind)
            }
        case .none: break
        }
    }

    /// The inside of a hat, from its `edge` in to the head: over a shaved head there is nothing else to see up there.
    private mutating func line(_ edge: [P], _ swatch: TinyPerson.Swatch) {
        let n = UInt32(edge.count), outer = UInt32(mesh.positions.count)
        for p in edge { mesh.vertex(p, [0, -1, 0], swatch, bind) }
        for p in edge {
            let from = P(0, p.y + 0.05, 0), out = simd_normalize(P(p.x, 0, p.z))
            mesh.vertex(from + out * (F.reach(person.skull, from: from, along: out, most: 2) - 0.04), [0, -1, 0], swatch, bind)
        }
        mesh.strip(outer + n, outer, count: Int(n), closed: true)
    }

    /// A soft cap: a full crown, a band and a short brim, high enough that the eyes show under it from a game's camera.
    private mutating func cap(_ main: TinyPerson.Swatch, _ trim: TinyPerson.Swatch) {
        let H = person.headHalf, tall = max(H.y - 1.10, 0), front: Float = 0.56, dip: Float = 0.20
        let r = P(H.x + 0.18, 1.06 + tall, H.z + 0.15), middle = P(-0.05, 0.42, 0)
        shapes.append { [self] p in F.meet(F.ellipsoid(p, middle, r), brimLine(p, front: front, dip: dip) - p.y, 0.05) }
        let sides = detail(36, 20), up = detail(9, 6)
        var last: UInt32?
        for k in 0..<up {
            let row = UInt32(mesh.positions.count)
            for i in 0..<sides {
                let a = Float(i) / Float(sides) * 2 * .pi
                let edge = brimLine([cos(a) * r.x + middle.x, 0, 0], front: front, dip: dip)
                let low = asin(min(max((edge - middle.y) / r.y, -0.9), 0.9))
                let t = low + (.pi / 2 - low) * Float(k) / Float(up)
                // Fuller than a ball, and stitched in six panels.
                let full = pow(cos(t), 0.80), d = P(full * cos(a), sin(t), full * sin(a))
                if detail == .close, i % 6 == 0 { mesh.grooves[mesh.positions.count] = 0.35 }
                mesh.vertex(middle + d * r, simd_normalize(P(cos(t) * cos(a), sin(t), cos(t) * sin(a)) / r), main, bind)
            }
            if let last { mesh.strip(last, row, count: sides, closed: true) }
            last = row
        }
        let crown = middle + P(0, r.y, 0)
        if let last { mesh.fan(mesh.vertex(crown, [0, 1, 0], main, bind), last, count: sides, closed: true) }
        mesh.ball(crown + P(0, 0.015, 0), [0.13, 0.065, 0.13], sides: detail(12, 8), trim, bind)
        let band = (0..<sides).map { i -> (P, P) in
            let a = Float(i) / Float(sides) * 2 * .pi, d = P(cos(a), 0, sin(a))
            let y = brimLine([cos(a) * r.x + middle.x, 0, 0], front: front, dip: dip)
            let round = pow(max(1 - ((y - middle.y) / r.y) * ((y - middle.y) / r.y), 0), 0.40)
            return ([middle.x + cos(a) * r.x * round, y + 0.02, sin(a) * r.z * round], d)
        }
        mesh.cord(band.map(\.0), out: band.map(\.1), tube: [0.05, 0.10], sides: detail(8, 6), closed: true, trim, bind)
        line(band.map(\.0), trim)
        // The brim: an oval board curling down at its sides, tipped up a little.
        let across = detail(18, 11), tip = Quat(angle: 0.10, axis: [0, 0, 1]), at = P(H.x * 0.80, front + 0.03, 0)
        var rows: [UInt32] = []
        for (face, inset) in [(Float(1), Float(0)), (1, 0.94), (0, 1), (-1, 0.94), (-1, 0)] {
            rows.append(UInt32(mesh.positions.count))
            for i in 0..<across {
                let a = (Float(i) / Float(across - 1) - 0.5) * .pi * 1.04
                let x = cos(a) * 0.84 * inset, z = sin(a) * H.z * 0.80 * (inset == 0 ? 0.97 : inset)
                let y = -0.20 * (z / H.z) * (z / H.z) + face * 0.045
                let n = face == 0 ? P(cos(a), 0, sin(a)) : simd_normalize(P(0, face, face * 0.40 * z / (H.z * H.z)))
                mesh.vertex(at + tip.act([inset == 0 ? -0.12 : x, y, z]), tip.act(n), trim, bind)
            }
        }
        for k in 0..<4 { mesh.strip(rows[k], rows[k + 1], count: across, closed: false) }
        let reach = P(0.84, 0.06, H.z * 0.80)
        shapes.append { F.ellipsoid(tip.conjugate.act($0 - at), .zero, reach) }
    }

    // MARK: Extras

    mutating func addExtra() {
        let H = person.headHalf, eye = TinyPerson.faceLayout(person.look.head).eye
        if person.look.eyes == 5 { spectacles(eye, H, shades: true) } else if person.look.extra == 1 { spectacles(eye, H, shades: false) }
        switch person.look.extra {
        case 4:   // Headphones: a band over the top (over a cap too) and a padded cup on each ear.
            let wide = person.hat == .none ? Float(0.20) : 0.34, n = detail(18, 11)
            let line = (0..<n).map { i -> (P, P) in
                let a = (Float(i) / Float(n - 1) - 0.5) * .pi * 1.02, d = P(0, cos(a), sin(a))
                return (P(-0.04, d.y * (H.y + wide + 0.06), d.z * (H.z + 0.13)), d)
            }
            mesh.cord(line.map(\.0), out: line.map(\.1), tube: [0.055, 0.13], sides: detail(8, 6), closed: false, .dark, bind)
            for s in [Float(-1), 1] {
                mesh.ball([-0.04, -0.12, s * (H.z + 0.13)], [0.31, 0.35, 0.15], sides: detail(18, 10), .dark, bind)
                mesh.ball([-0.04, -0.12, s * (H.z + 0.24)], [0.21, 0.25, 0.08], sides: detail(16, 9), .hat, bind)
            }
        case 6:   // A towelling headband.
            guard person.hat == .none else { break }
            let n = detail(36, 20)
            let line = (0..<n).map { i -> (P, P) in
                let a = Float(i) / Float(n) * 360, slope = 52 + 8 * (1 - cos(F.radians(a)))
                let q = skin(slope, a)
                return (q.0 + q.1 * (person.look.hair == 0 ? 0.03 : 0.16), q.1)
            }
            mesh.cord(line.map(\.0), out: line.map(\.1), tube: [0.075, 0.155], sides: detail(8, 6), closed: true, .hat, bind)
        case 7:   // Earrings: a gold ball on each lobe.
            for s in [Float(-1), 1] {
                mesh.ball([-0.03, hidesEars ? -0.44 : -0.39, s * (H.z + (hidesEars ? 0.20 : 0.08))], P(repeating: 0.075), sides: detail(12, 7), .gold, bind)
            }
        default: break
        }
    }

    private mutating func spectacles(_ eye: SIMD2<Float>, _ H: SIMD3<Float>, shades: Bool) {
        let size = shades ? SIMD2<Float>(0.34, 0.27) : SIMD2<Float>(0.335, 0.325)
        for s in [Float(-1), 1] {
            // A lens stands just clear of the face where its eye is, turned to the face's curve there.
            let q = skin(simd_normalize(P(1, eye.y, s * eye.x * 1.04)))
            let look = simd_normalize(P(1, 0, q.1.z * 0.55)), side = simd_normalize(simd_cross(P(0, 1, 0), look))
            let c = P(q.0.x, eye.y, s * eye.x * 1.04) + look * 0.15
            let n = detail(26, 14)
            let ring = (0..<n).map { i -> (P, P) in
                let a = Float(i) / Float(n) * 2 * .pi, d = P(0, 1, 0) * (sin(a) * size.y) + side * (cos(a) * size.x)
                return (c + d, simd_normalize(d))
            }
            mesh.cord(ring.map(\.0), out: ring.map(\.1), tube: [0.043, 0.048], sides: detail(8, 5), closed: true, .dark, bind)
            if shades {
                let rim = UInt32(mesh.positions.count)
                for r in ring { mesh.vertex(r.0, simd_normalize(look + r.1 * 0.45), .dark, bind) }
                mesh.fan(mesh.vertex(c + look * 0.05, look, .dark, bind), rim, count: n, closed: true)
            }
            // The arm back to the ear, and half the bridge.
            let hinge = c + side * (size.x * (simd_dot(side, P(0, 0, s)) > 0 ? 1 : -1)) + P(0, 0.05, 0)
            let ear = P(-0.05, 0.06, s * (H.z + 0.07)), middle = (hinge + ear) / 2 + P(0, 0, s * 0.07)
            mesh.cord([hinge, middle, ear], out: [[0, 1, 0], [0, 1, 0], [0, 1, 0]], tube: [0.036, 0.036], sides: detail(6, 5), closed: false, .dark, bind)
            let nose = skin(simd_normalize(P(1, 0.0, 0)))
            let inner = c - side * (size.x * (simd_dot(side, P(0, 0, s)) > 0 ? 1 : -1)) + P(0, 0.05, 0)
            mesh.cord([inner, P(max(nose.0.x + 0.06, inner.x), eye.y + 0.10, 0)], out: [[0, 1, 0], [0, 1, 0]], tube: [0.036, 0.036], sides: detail(6, 5), closed: false, .dark, bind)
        }
    }

    // MARK: Facial hair

    /// A moustache, beard or goatee, sculpted like the hair (stubble is painted).
    mutating func addBeard() {
        let kind = person.look.facialHair
        guard kind >= 2 else { return }
        let mouth = TinyPerson.faceLayout(person.look.head).mouth
        // On the face at a height and a distance across, `out` proud of it.
        let at = { [self] (up: Float, across: Float, out: Float) -> (P, P) in
            var d = simd_normalize(P(1, up, across))
            for _ in 0..<3 {
                let p = skin(d).0
                d = simd_normalize(P(max(p.x, 0.1), up, across))
            }
            let q = skin(d)
            return (q.0 + q.1 * out, q.1)
        }
        if kind == 2 || kind == 3 {
            for s in [Float(-1), 1] {
                let path = [at(mouth + 0.175, s * 0.015, 0.03), at(mouth + 0.17, s * 0.13, 0.065), at(mouth + 0.10, s * 0.28, 0.055), at(mouth + 0.05, s * 0.42, 0.02)]
                lay(path, [[0.05, 0.05], [0.085, 0.065], [0.075, 0.055], [0.018, 0.02]], sides: detail(9, 6))
            }
        }
        if kind == 3 {
            // The beard: from the ears down round the jaw, below the mouth.
            let across = detail(30, 17), down = detail(8, 5)
            var rows: [UInt32] = []
            let edge = { (a: Float) -> Float in
                let side = TinyField.ease(18, 78, abs(a))
                return (mouth - 0.13) + (0.02 - mouth + 0.13) * side
            }
            for k in 0...(down + 1) {
                rows.append(UInt32(mesh.positions.count))
                for i in 0..<across {
                    let a = (Float(i) / Float(across - 1) - 0.5) * 2 * 96
                    let t = max(Float(k) - 1, 0) / Float(down)
                    // Down from the edge on the cheek to under the chin.
                    let top = theta(height: edge(a), phi: a), low: Float = 158
                    let q = skin(top + (low - top) * t, a)
                    let fade = TinyField.ease(96, 84, abs(a)) * TinyField.ease(0, 0.10, Float(k) > 0 ? 0.2 : 0)
                    let out = k == 0 ? -0.03 : (0.095 + 0.05 * sin(t * .pi) + 0.035 * cos(F.radians(a) * 9) * t) * fade - 0.02 * (1 - fade)
                    mesh.vertex(q.0 + q.1 * out, k == 0 ? simd_normalize(q.1 + P(0, 0.9, 0)) : q.1, .hair, bind)
                }
            }
            for k in 0..<(rows.count - 1) { mesh.strip(rows[k], rows[k + 1], count: across, closed: false) }
        }
        if kind == 4 {
            for a in [Float(-0.12), 0, 0.12] {
                let path = [at(mouth - 0.15, a, 0.01), at(mouth - 0.27, a * 1.15, 0.075), at(mouth - 0.42, a * 0.8, 0.10)]
                lay(path + [(path[2].0 + P(-0.02, -0.17, -a * 0.3), path[2].1)], [[0.05, 0.03], [0.10, 0.075], [0.095, 0.08], [0.02, 0.02]], sides: detail(9, 6))
            }
        }
    }

    /// How far down from straight up the skin is at `height` above the head's middle, round at `phi` (degrees).
    func theta(height: Float, phi: Float) -> Float {
        var low: Float = 5, high: Float = 175
        for _ in 0..<14 {
            let mid = (low + high) / 2
            if skin(mid, phi).0.y > height { low = mid } else { high = mid }
        }
        return (low + high) / 2
    }
}
