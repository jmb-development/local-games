import Foundation
import GameCore
#if canImport(simd)
import simd
#endif

/// The hair: every style and cut an `AvatarLook` can have, sculpted from a shell over the head, its edge following the
/// hairline exactly, and locks lying on it: tapering strands, each a tube of its own, so their edges stay sharp with few
/// triangles.
///
/// Places on the head are given in degrees down from the crown and round from straight ahead to the figure's right, and a
/// height off the skin. Under a hat the same hair is built, pressed flat where the hat covers it and left out where none of
/// it would show.
extension TinyPerson.HeadBuilder {
    /// A point of a lock: down, round, off the skin.
    typealias Spot = (theta: Float, phi: Float, out: Float)

    // MARK: Tools

    /// The height of a hat's edge at `p`; hair above it is covered.
    private func covered(_ p: SIMD3<Float>) -> Bool {
        switch person.hat {
        case .teamCap, .cap: return p.y > brimLine(p, front: 0.52, dip: 0.20)
        case .beanie: return p.y > 0.42 + 0.10 * p.x
        case .crown, .none: return false
        }
    }
    private var isUnderHat: Bool { ![.none, .crown].contains(person.hat) }

    /// Puts a strand on through points already found.
    mutating func lay(_ path: [(SIMD3<Float>, SIMD3<Float>)], _ sizes: [SIMD2<Float>], sides: Int, _ swatch: TinyPerson.Swatch = .hair) {
        mesh.strand(path.map(\.0), out: path.map(\.1), sizes: sizes, sides: sides, swatch, bind)
        for i in 0..<(path.count - 1) {
            let a = path[i].0, b = path[i + 1].0, ra = min(sizes[i].x, sizes[i].y), rb = min(sizes[i + 1].x, sizes[i + 1].y)
            strands.append(Strand(a, b, ra, rb))
        }
    }

    /// A lock through `spots`, `wide` and `thick` at each, drawn as a smooth curve.
    mutating func lock(_ spots: [Spot], wide: [Float], thick: [Float]? = nil, _ swatch: TinyPerson.Swatch = .hair) {
        let thick = thick ?? wide.map { $0 * 0.72 }
        let points = spots.map { s -> (P, P) in
            let q = skin(s.theta, s.phi)
            return (q.0 + q.1 * s.out, q.1)
        }
        curve(points, wide: wide, thick: thick, swatch)
    }

    /// A lock combed the shortest way over the head from one place to another, standing `high` off it on the way.
    mutating func sweep(_ from: Spot, _ to: Spot, high: Float, wide: [Float], thick: [Float]) {
        let a = simd_normalize(skin(from.theta, from.phi).0), b = simd_normalize(skin(to.theta, to.phi).0)
        let angle = acos(min(max(simd_dot(a, b), -0.999), 0.999)), n = wide.count
        let points = (0..<n).map { i -> (P, P) in
            let t = Float(i) / Float(n - 1)
            let q = skin(simd_normalize(a * (sin((1 - t) * angle) / sin(angle)) + b * (sin(t * angle) / sin(angle))))
            return (q.0 + q.1 * (from.out + (to.out - from.out) * t + high * sin(t * .pi).squareRoot()), q.1)
        }
        curve(points, wide: wide, thick: thick)
    }

    /// A lock through points in the head's own frame.
    mutating func curve(_ points: [(SIMD3<Float>, SIMD3<Float>)], wide: [Float], thick: [Float], _ swatch: TinyPerson.Swatch = .hair) {
        // Under a hat, a lock starts inside the head and comes out where the hat ends.
        if points.allSatisfy({ covered($0.0) }) { return }
        let points = points.map { point -> (P, P) in
            guard covered(point.0) else { return point }
            let q = skin(simd_normalize(point.0))
            return (q.0 - q.1 * 0.07, q.1)
        }
        let steps = detail(3, 2), n = points.count
        var path: [(P, P)] = [], sizes: [SIMD2<Float>] = []
        func at<T: SIMD>(_ v: (Int) -> T, _ i: Int, _ t: T.Scalar) -> T where T.Scalar: BinaryFloatingPoint {
            // Catmull-Rom through the points.
            let a = v(max(i - 1, 0)), b = v(i), c = v(min(i + 1, n - 1)), d = v(min(i + 2, n - 1)), t2 = t * t, t3 = t2 * t
            let p1: T = b * 2 + (c - a) * t
            let p2: T = (a * 2 - b * 5 + c * 4 - d) * t2
            let p3: T = (b * 3 - a - c * 3 + d) * t3
            return (p1 + p2 + p3) / 2
        }
        for i in 0..<(n - 1) {
            for k in 0..<steps {
                let t = Float(k) / Float(steps)
                let up = points[i].1 + (points[i + 1].1 - points[i].1) * t
                path.append((at({ points[$0].0 }, i, t), simd_length(up) > 1e-3 ? simd_normalize(up) : points[i].1))
                let s = at({ SIMD2(wide[$0], thick[$0]) }, i, t)
                sizes.append(SIMD2(max(s.x, 0.012), max(s.y, 0.012)))
            }
        }
        path.append(points[n - 1])
        sizes.append(SIMD2(max(wide[n - 1], 0.012), max(thick[n - 1], 0.012)))
        lay(path, sizes, sides: detail(9, 6), swatch)
    }

    /// A round tuft or curl: how big, and how flat to the head.
    mutating func tuft(_ s: Spot, _ r: Float, flat: Float = 1, _ swatch: TinyPerson.Swatch = .hair) {
        let q = skin(s.theta, s.phi), c = q.0 + q.1 * s.out
        if covered(c + P(0, r * 0.5, 0)) { return }
        let up = simd_normalize(simd_cross(abs(q.1.y) < 0.9 ? P(0, 1, 0) : P(1, 0, 0), q.1))
        let turn = Quat(columns: simd_cross(q.1, up), q.1, up)
        mesh.ball(c, [r, r * flat, r], turn: turn, sides: detail(14, 10), swatch, bind)
        strands.append(Strand(c, c, r * 0.95, r * 0.95))
    }

    /// The hairline: a height above the head's middle that dips from the brow (`front`) round the ears (`side`) to the
    /// nape (`back`), as degrees down from the crown.
    func hairline(_ phi: Float, front: Float, side: Float, back: Float, wide: Float = 0.90) -> Float {
        let a = abs(F.radians(phi > 180 ? phi - 360 : phi))
        let t = F.ease(wide * 0.42, wide * 0.42 + 0.72, a), u = F.ease(1.75, 2.45, a)
        let bow = 0.10 * cos(min(a / (wide * 0.95), 1) * .pi / 2) - 0.05
        return theta(height: front * (1 - t) + t * (side * (1 - u) + back * u) + bow, phi: phi)
    }

    /// The shell of the hair, `thick` off the head, down to a hairline and rounded in under at it. `comb` runs grooves
    /// down it: how many round the head, how deep, and how far they lean round on the way (degrees).
    mutating func shell(front: Float, side: Float, back: Float, thick: Float, wide: Float = 0.90, _ swatch: TinyPerson.Swatch = .hair,
                        comb: (count: Int, deep: Float, lean: Float)? = nil) {
        let round = comb.map { detail($0.count * 4, max($0.count * 2, 32)) } ?? detail(48, 32), down = detail(11, 8)
        let edges = (0..<round).map { hairline(Float($0) / Float(round) * 360, front: front, side: side, back: back, wide: wide) }
        var rows: [UInt32] = []
        // How far down (1 the hairline), how far off the skin, how far its surface faces down there.
        let roll: [(Float, Float, Float)] = [(1.0, 0.80, 0.55), (1.0, 0.25, 1.6), (0.985, -0.35, 2.5)]
        for k in 1...(down + roll.count) {
            let edge = k > down ? roll[k - down - 1] : nil
            let t = edge?.0 ?? Float(k) / Float(down) * 0.955
            rows.append(UInt32(mesh.positions.count))
            for i in 0..<round {
                let phi = Float(i) / Float(round) * 360, theta = edges[i] * t
                let q = skin(theta, phi)
                let flat = covered(q.0) ? min(thick, 0.05) : thick
                var out = (edge.map { $0.1 } ?? 1) * flat
                var n = q.1
                if let comb, edge == nil {
                    let wave = F.radians((phi + comb.lean * t) * Float(comb.count))
                    let grow = F.ease(0.1, 0.5, t)
                    out += comb.deep * cos(wave) * grow
                    let along = simd_normalize(simd_cross(P(0, 1, 0), q.1))
                    n = simd_normalize(n - along * (sin(wave) * comb.deep * Float(comb.count) * grow * (flat > 0.06 ? 0.75 : 0)))
                }
                if let edge {
                    let lower = skin(theta + 2, phi).0 - skin(theta - 2, phi).0
                    n = simd_normalize(n + simd_normalize(lower) * edge.2)
                }
                mesh.vertex(q.0 + q.1 * out, n, swatch, bind)
            }
        }
        let top = skin(0, 0)
        mesh.fan(mesh.vertex(top.0 + top.1 * (isUnderHat ? min(thick, 0.05) : thick), top.1, swatch, bind), rows[0], count: round, closed: true)
        for k in 0..<(rows.count - 1) { mesh.strip(rows[k], rows[k + 1], count: round, closed: true) }
        let lift = isUnderHat ? Float(0.04) : thick
        let builder = (person: person, edges: edges)
        shapes.append { p in
            // Only its edge matters to the shading: over the skin above the hairline.
            let l = max(simd_length(p), 1e-4), a = atan2(p.z, p.x) / (2 * .pi) * Float(round)
            let i = ((Int(a.rounded()) % round) + round) % round
            let theta = acos(min(max(p.y / l, -1), 1)) * 180 / .pi
            return max(builder.person.skull(p) - lift, (theta - builder.edges[i]) * l * .pi / 180)
        }
    }

    // MARK: Styles

    mutating func addHair() {
        let cut = person.look.cutIndex
        switch person.look.hair {
        case 1: short(cut)
        case 7, 8: short(cut)
        case 2: curly(cut)
        case 3: long(cut)
        case 4: bun(cut)
        case 5: mohawk(cut)
        case 6: spiky(cut)
        default: if cut == 1 { cropped(back: -0.55, proud: 0.4) }
        }
    }

    /// Hair clipped close to the head. All that shows of it under a cap is a band round the back, where smooth it would look
    /// like part of the cap, so there it is short hair with an edge of tips; in the hair's own colour when there is
    /// longer hair on top. `proud` is how far those locks stand off the head, 1 for a finger's width.
    private mutating func cropped(front: Float = 0.64, side: Float = -0.10, back: Float, thick: Float = 0.018, under: TinyPerson.Swatch = .buzz,
                                  proud: Float = 1) {
        guard isUnderHat else { return shell(front: front, side: side, back: back, thick: thick, .buzz) }
        shell(front: 0.56, side: side, back: back + 0.06, thick: 0.05 * proud, wide: 1.22, under, comb: (26, 0.014, 6))
        for (i, phi) in stride(from: Float(66), through: 294, by: 15.2).enumerated() {
            let edge = hairline(phi, front: 0.56, side: side, back: back + 0.06, wide: 1.22)
            lock([(edge - 34, phi - 3, 0.03 * proud), (edge - 15, phi, 0.085 * proud), (edge + (i % 2 == 0 ? Float(5) : 9) * proud, phi + 4, 0.02 * proud)],
                 wide: [0.09, 0.145, 0.03], thick: [0.05 * proud, 0.075 * proud, 0.025 * proud], under)
        }
    }

    /// Tidy sides and back below a longer top: locks down past the ears and at the nape.
    private mutating func sidesAndBack(full: Float = 1, low: Float = 0) {
        for s in [Float(-1), 1] {
            lock([(48, s * 92, 0), (66, s * 89, 0.11 * full), (86, s * 85, 0.12 * full), (104 + low, s * 80, 0.04)], wide: [0.10, 0.20, 0.17, 0.04])
        }
        for (i, phi) in stride(from: Float(114), through: 246, by: 22).enumerated() {
            lock([(40, phi, -0.02), (62, phi + 3, 0.12 * full), (90, phi + 4, 0.15 * full), (112 + low, phi + 1, 0.12 * full), (124 + low + (i % 2 == 0 ? Float(0) : 5), phi - 4, 0.03)],
                 wide: [0.10, 0.25, 0.27, 0.20, 0.04])
        }
    }

    private mutating func short(_ cut: Int) {
        switch cut {
        case 1:   // A side part: combed over from the figure's left, close on the other side.
            shell(front: 0.54, side: -0.20, back: -0.62, thick: 0.10, comb: (20, 0.010, 0))
            // Over the top from the parting, which runs back from the brow, and down the far side.
            for i in 0..<7 {
                let t = Float(i) / 6
                let from: Spot = (50 - 26 * t, -40 - 105 * t, 0.06), to: Spot = (62 + 16 * t, 34 + 100 * t, 0.07)
                sweep(from, to, high: 0.17 - 0.03 * t, wide: [0.08, 0.20, 0.24, 0.23, 0.17, 0.04], thick: [0.05, 0.12, 0.15, 0.14, 0.10, 0.03])
            }
            for i in 0..<4 {
                let t = Float(i) / 3
                sweep((48 - 24 * t, -48 - 100 * t, 0.05), (84 + 14 * t, -76 - 78 * t, 0.05), high: 0.08,
                      wide: [0.07, 0.19, 0.22, 0.17, 0.05], thick: [0.04, 0.08, 0.10, 0.08, 0.03])
            }
            sidesAndBack(full: 0.85)
        case 2:   // A crop: short all over, brushed forward to a choppy edge.
            shell(front: 0.52, side: -0.14, back: -0.55, thick: 0.10, comb: (22, 0.012, 0))
            for (i, phi) in stride(from: Float(-58), through: 58, by: 19.3).enumerated() {
                lock([(26, phi * 0.8, 0.10), (44, phi, 0.17), (59 + (i % 2 == 0 ? Float(4) : 0), phi + 3, 0.11)], wide: [0.13, 0.17, 0.06], thick: [0.08, 0.10, 0.05])
            }
            for phi in [Float(-70), -30, 10, 50, 90, 135, 180, -135] { lock([(4, phi, 0.10), (20, phi + 10, 0.15), (36, phi + 14, 0.08)], wide: [0.12, 0.17, 0.05], thick: [0.07, 0.09, 0.04]) }
        case 3:   // A chunky fringe, swept across.
            shell(front: 0.50, side: -0.22, back: -0.64, thick: 0.11, comb: (20, 0.012, 14))
            for (i, phi) in [Float(-70), -46, -22, 2, 26, 50].enumerated() {
                lock([(20, phi - 32, 0.13), (44, phi - 12, 0.22), (60, phi + 6, 0.20), (69 + (i % 2 == 0 ? Float(0) : 4), phi + 18, 0.10)], wide: [0.22, 0.27, 0.20, 0.04])
            }
            sidesAndBack()
            for phi in [Float(96), 140, 184, 228, 268] { lock([(6, phi - 20, 0.10), (32, phi, 0.23), (56, phi + 6, 0.20), (74, phi + 8, 0.10)], wide: [0.16, 0.31, 0.24, 0.04]) }
        default:  // Short: brushed up and over at the front, neat round the sides.
            shell(front: 0.54, side: -0.16, back: -0.60, thick: 0.10, comb: (20, 0.012, -10))
            for (i, phi) in [Float(-54), -30, -6, 18, 42].enumerated() {
                lock([(56, phi - 4, 0.06), (43, phi, 0.26 + 0.03 * Float(i % 2)), (24, phi + 14, 0.31), (10, phi + 60, 0.16)], wide: [0.14, 0.20, 0.20, 0.06])
            }
            for phi in [Float(84), 128, 172, 216, 260] { lock([(8, phi - 24, 0.11), (32, phi, 0.22), (54, phi + 4, 0.18), (72, phi + 6, 0.08)], wide: [0.16, 0.29, 0.23, 0.04]) }
            sidesAndBack(full: 0.8)
        }
        if person.look.hair == 7 || person.look.hair == 8, cut != 1 {
            // A little hair always shows at the brow under their own hat.
            for (i, phi) in [Float(-32), -10, 14, 38].enumerated() {
                lock([(50, phi, 0.05), (60, phi + 5, 0.10), (69 + Float(i % 2) * 3, phi + 11, 0.05)], wide: [0.15, 0.14, 0.035])
            }
        }
    }

    private mutating func curly(_ cut: Int) {
        var seed = SeededCurls(state: UInt64(11 + cut))
        /// Rows of curls: how far down, how many round, how big and how far off the skin; none over the face.
        func rows(_ rows: [(Float, Int, Float, Float)], open: (Float) -> Float) {
            for (theta, n, r, out) in rows {
                for i in 0..<n {
                    let phi = Float(i) / Float(n) * 360 + theta * 1.7 + seed.next(-5, 5)
                    let round = abs(phi.truncatingRemainder(dividingBy: 360)), a = min(round, 360 - round)
                    if a < open(theta) { continue }
                    tuft((theta + seed.next(-5, 5), phi, out + seed.next(-0.03, 0.05)), r * seed.next(0.86, 1.16))
                }
            }
        }
        let face = { (theta: Float) -> Float in theta < 58 ? 0 : theta < 70 ? 46 : theta < 84 ? 58 : 80 }
        switch cut {
        case 2:   // Coils: small and tight all over.
            shell(front: 0.50, side: -0.26, back: -0.58, thick: 0.17)
            rows(detail == .close
                 ? [(5, 2, 0.20, 0.15), (18, 7, 0.20, 0.15), (31, 12, 0.20, 0.15), (44, 16, 0.20, 0.15), (57, 19, 0.195, 0.14), (70, 21, 0.19, 0.13), (83, 21, 0.185, 0.12), (96, 20, 0.18, 0.10), (108, 18, 0.16, 0.07)]
                 : [(6, 1, 0.26, 0.12), (24, 6, 0.26, 0.12), (42, 10, 0.26, 0.12), (60, 13, 0.25, 0.11), (78, 13, 0.24, 0.10), (96, 13, 0.22, 0.07)], open: face)
        case 3:   // Curls on top, the sides cropped close.
            cropped(front: 0.58, back: -0.55, thick: 0.02, under: .hair)
            shell(front: 0.52, side: 0.42, back: 0.34, thick: 0.16)
            rows([(6, 1, 0.36, 0.22), (26, 7, 0.35, 0.22), (47, 12, 0.31, 0.17), (60, 13, 0.24, 0.10)], open: { _ in 0 })
        case 1:   // Big curls.
            shell(front: 0.48, side: -0.28, back: -0.60, thick: 0.18)
            rows([(6, 1, 0.44, 0.20), (29, 7, 0.42, 0.20), (50, 11, 0.39, 0.17), (71, 13, 0.37, 0.15), (92, 13, 0.34, 0.12), (111, 11, 0.29, 0.06)],
                 open: { $0 < 60 ? 0 : $0 < 86 ? 58 : 84 })
        default:
            shell(front: 0.50, side: -0.24, back: -0.58, thick: 0.17)
            rows([(7, detail(2, 1), 0.31, 0.17), (25, 8, 0.31, 0.17), (42, 13, 0.30, 0.16), (59, 16, 0.29, 0.14), (76, detail(17, 16), 0.27, 0.12), (93, detail(16, 15), 0.25, 0.09), (108, detail(13, 12), 0.21, 0.05)], open: face)
        }
    }

    private mutating func long(_ cut: Int) {
        let H = person.headHalf
        /// Smooth hair drawn from the middle parting down each side and back.
        func parted(_ m: inout Self, low: Float) {
            m.shell(front: 0.66, side: low, back: -0.66, thick: 0.11)
            for s in [Float(-1), 1] {
                m.lock([(5, s * 30, 0.11), (30, s * 34, 0.22), (56, s * 52, 0.23), (82, s * 72, 0.17), (104, s * 82, 0.08)], wide: [0.12, 0.26, 0.27, 0.22, 0.07])
                m.lock([(6, s * 90, 0.11), (38, s * 84, 0.21), (72, s * 96, 0.21), (106, s * 104, 0.12)], wide: [0.14, 0.31, 0.30, 0.12])
                m.lock([(10, s * 140, 0.12), (46, s * 134, 0.20), (84, s * 140, 0.19), (116, s * 146, 0.08)], wide: [0.18, 0.32, 0.31, 0.12])
            }
            m.lock([(4, 180, 0.12), (46, 180, 0.20), (90, 180, 0.18), (120, 180, 0.08)], wide: [0.20, 0.32, 0.32, 0.14])
        }
        /// Where long hair ends: the top of the shoulders.
        let end: Float = -TinyPerson.headUp - person.lift + 0.02
        switch cut {
        case 1:   // A ponytail, high at the back.
            let high: Float = isUnderHat ? 97 : 62   // Under a hat's back edge, tied low.
            pulledBack(to: (high, 180), thick: 0.09)
            let root = skin(high, 180), tie = root.0 + root.1 * 0.16, back = P(-1, 0, 0)
            mesh.ball(tie, [0.13, 0.17, 0.17], sides: detail(12, 8), .hat, bind)
            for z in [Float(-0.13), 0, 0.13] {
                curve([(tie + P(0, 0, z * 0.4), [0, 1, 0]), (tie + P(-0.34, 0.12, z), simd_normalize([-0.5, 1, 0])), (tie + P(-0.56, -0.28, z * 1.2), back),
                       (tie + P(-0.50, -0.80, z), back), (tie + P(-0.36, -1.22 - abs(z), z * 0.3), back)],
                      wide: [0.10, 0.20, 0.23, 0.18, 0.03], thick: [0.10, 0.18, 0.20, 0.16, 0.03])
            }
        case 2:   // Two braids, forward over the shoulders.
            parted(&self, low: -0.32)
            for s in [Float(-1), 1] {
                let top = P(-0.02, -0.46, s * (H.z + 0.10)), foot = P(0.34, end - 0.52, s * (H.z * 0.62 + 0.18))
                let n = 6
                for i in 0..<n {
                    let t = Float(i) / Float(n - 1), at = top + (foot - top) * t + P(0.10, 0, s * 0.12) * sin(t * .pi)
                    let r = 0.205 - 0.055 * t
                    mesh.ball(at + P(0, 0, (i % 2 == 0 ? 0.045 : -0.045)), [r * 0.92, r * 0.74, r],
                              turn: Quat(angle: i % 2 == 0 ? 0.5 : -0.5, axis: [1, 0, 0]), sides: detail(12, 7), .hair, bind)
                    strands.append(Strand(at, at, r * 0.8, r * 0.8))
                }
                mesh.ball(foot + P(0.02, -0.13, 0), [0.10, 0.075, 0.10], sides: detail(10, 7), .hat, bind)
                curve([(foot + P(0.02, -0.14, 0), [1, 0, 0]), (foot + P(0.03, -0.26, 0), [1, 0, 0]), (foot + P(0.02, -0.42, 0), [1, 0, 0])],
                      wide: [0.06, 0.12, 0.03], thick: [0.06, 0.11, 0.03])
            }
        case 3:   // A bob: full, turned in at the jaw, with a straight fringe.
            shell(front: 0.44, side: -0.30, back: -0.62, thick: 0.13)
            for phi in stride(from: Float(-44), through: 44, by: 17.6) {
                lock([(16, phi * 0.9, 0.12), (40, phi, 0.21), (58, phi, 0.19), (71, phi, 0.11)], wide: [0.14, 0.23, 0.21, 0.12], thick: [0.10, 0.15, 0.13, 0.06])
            }
            for (i, phi) in ([68, 92, 116, 140, 164] as [Float]).flatMap({ [$0, -$0] }).enumerated() {
                let q = skin(96, phi).0, out = simd_normalize(P(q.x, 0, q.z))
                let a = skin(10, phi), b = skin(46, phi), c = skin(80, phi)
                curve([(a.0 + a.1 * 0.12, a.1), (b.0 + b.1 * 0.23, b.1), (c.0 + c.1 * 0.24, c.1), (q + out * 0.27 + P(0, -0.22, 0), out),
                       (q + out * 0.08 + P(0, -0.58 - 0.02 * Float(i % 3), 0), simd_normalize(out - P(0, 0.6, 0)))],
                      wide: [0.16, 0.30, 0.31, 0.29, 0.14], thick: [0.12, 0.20, 0.21, 0.19, 0.07])
            }
        default:  // Long and loose.
            parted(&self, low: -0.34)
            for (i, phi) in ([78, 100, 124, 150, 176] as [Float]).flatMap({ [$0, -$0] }).enumerated() {
                let a = skin(64, phi), b = skin(92, phi), out = simd_normalize(P(b.0.x, 0, b.0.z)), side = abs(phi) < 90
                let foot = P(b.0.x * (side ? 1.6 : 0.88) + (side ? 0.10 : 0), end - (side ? 0.10 : 0.30) - 0.05 * Float(i % 2), b.0.z * 0.92) + out * 0.16
                curve([(a.0 - a.1 * 0.02, a.1), (b.0 + b.1 * 0.19, b.1), ((b.0 + foot) / 2 + out * 0.24 + P(0, -0.04, 0), out), (foot, out)],
                      wide: [0.12, 0.31, 0.29, 0.07], thick: [0.08, 0.20, 0.19, 0.06])
            }
        }
    }

    /// Hair drawn back smoothly from the brow and ears to `knot` (down, round), its strands showing.
    private mutating func pulledBack(to knot: (Float, Float), thick: Float) {
        shell(front: 0.50, side: -0.12, back: -0.52, thick: thick)
        for phi in stride(from: Float(-168), through: 168, by: 24) {
            let edge = hairline(phi, front: 0.50, side: -0.12, back: -0.52)
            sweep((edge - 6, phi, thick * 0.4), (knot.0, knot.1, thick), high: 0.045, wide: [0.11, 0.18, 0.19, 0.18, 0.15, 0.09], thick: [0.04, 0.07, 0.08, 0.08, 0.07, 0.06])
        }
        for s in [Float(-1), 1] { lock([(74, s * 74, 0.05), (92, s * 71, 0.09), (108, s * 73, 0.06)], wide: [0.08, 0.075, 0.02]) }
    }

    /// A knot of hair wound round itself at `spot`.
    private mutating func knot(_ s: Spot, _ r: Float) {
        let q = skin(s.theta, s.phi), c = q.0 + q.1 * s.out
        if covered(c) { return }
        mesh.ball(c, P(repeating: r * 0.86), sides: detail(16, 9), .hair, bind)
        strands.append(Strand(c, c, r, r))
        // Three strands wound round it.
        let up = q.1, u = simd_normalize(simd_cross(abs(up.y) < 0.9 ? P(0, 1, 0) : P(1, 0, 0), up)), v = simd_cross(up, u)
        for k in 0..<3 {
            let turn = Float(k) * 2 * .pi / 3
            let path = (0..<5).map { i -> (P, P) in
                let t = Float(i) / 4, a = turn + t * 2.6, lift = (0.5 - t) * .pi * 0.86
                let d = u * (cos(a) * cos(lift)) + v * (sin(a) * cos(lift)) + up * -sin(lift)
                return (c + d * r * 0.88, d)
            }
            curve(path, wide: [0.35, 0.62, 0.66, 0.62, 0.25].map { $0 * r }, thick: [0.12, 0.24, 0.26, 0.24, 0.10].map { $0 * r })
        }
        mesh.cord((0..<detail(16, 10)).map { i in
            let a = Float(i) / Float(detail(16, 10)) * 2 * .pi
            return c - up * (r * 0.78) + (u * cos(a) + v * sin(a)) * r * 0.60
        }, out: (0..<detail(16, 10)).map { i in
            let a = Float(i) / Float(detail(16, 10)) * 2 * .pi
            return u * cos(a) + v * sin(a)
        }, tube: [0.07, 0.07], sides: detail(8, 5), closed: true, .hat, bind)
    }

    private mutating func bun(_ cut: Int) {
        switch cut {
        case 1:
            shell(front: 0.52, side: -0.12, back: -0.52, thick: 0.09, comb: (18, 0.012, 0))
            for s in [Float(-1), 1] {
                for phi in stride(from: Float(8), through: 176, by: 24) {
                    let edge = hairline(s * phi, front: 0.52, side: -0.12, back: -0.52)
                    sweep((edge - 6, s * phi, 0.04), (38, s * 82, 0.08), high: 0.045, wide: [0.11, 0.17, 0.17, 0.09], thick: [0.04, 0.07, 0.07, 0.05])
                }
                knot((38, s * 82, 0.40), 0.40)
            }
        case 2:   // A top knot over cropped sides.
            cropped(front: 0.60, back: -0.55, thick: 0.02, under: .hair)
            shell(front: 0.54, side: 0.44, back: 0.36, thick: 0.10)
            for phi in stride(from: Float(-160), through: 180, by: 30) {
                let edge = hairline(phi, front: 0.54, side: 0.44, back: 0.36)
                lock([(edge - 6, phi, 0.07), (edge * 0.5, phi, 0.15), (6, phi, 0.12)], wide: [0.14, 0.19, 0.08], thick: [0.06, 0.09, 0.07])
            }
            knot((4, 180, 0.42), 0.36)
        case 3:
            pulledBack(to: (100, 180), thick: 0.09)
            knot((101, 180, 0.34), 0.42)
        default:
            pulledBack(to: (20, 180), thick: 0.09)
            knot((20, 180, 0.46), 0.44)
        }
    }

    private mutating func mohawk(_ cut: Int) {
        cropped(side: -0.08, back: -0.52, under: .hair)
        if isUnderHat { return }
        // A crest of overlapping locks from the brow over to the nape, each leaning forward.
        let tall: Float = cut == 0 ? 1.0 : 0.62
        for (i, at) in [Float(54), 38, 21, 4, -14, -33, -52, -71].enumerated() {
            let high = tall * [0.50, 0.80, 0.98, 1, 0.94, 0.80, 0.60, 0.40][i] * 0.86
            func spot(_ degrees: Float, _ out: Float) -> Spot { (abs(degrees), degrees >= 0 ? 0 : 180, out) }
            let a = skin(abs(at), at >= 0 ? 0 : 180), b = skin(abs(at + 4), at + 4 >= 0 ? 0 : 180), c = skin(abs(at + 11), at + 11 >= 0 ? 0 : 180)
            let side = P(0, 0, 1)
            let points = [(a.0 - a.1 * 0.06, side), (b.0 + b.1 * high * 0.5, side), (c.0 + c.1 * high, side)]
            if points.allSatisfy({ covered($0.0) }) { continue }
            if covered(points[2].0) { continue }
            curve(points, wide: [0.24, 0.25, 0.09], thick: [cut == 0 ? 0.20 : 0.24, cut == 0 ? 0.17 : 0.21, 0.06])
        }
    }

    private mutating func spiky(_ cut: Int) {
        shell(front: 0.52, side: -0.14, back: -0.58, thick: 0.10)
        var seed = SeededCurls(state: UInt64(5 + cut))
        if cut == 0 {   // Spikes, up and out.
            for (theta, n, high) in [(Float(0), 1, Float(0.66)), (27, 6, 0.62), (52, 10, 0.50)] {
                for i in 0..<n {
                    let phi = Float(i) / Float(n) * 360 + (n == 10 ? 18 : 0)
                    let q = skin(theta, phi), up = simd_normalize(q.1 + P(-0.18, 0.62, 0)), across = simd_normalize(simd_cross(up, [0.2, 0.3, 1]))
                    if covered(q.0 + up * high * 0.4) { continue }
                    // Broad at the root, leaning back a little to its point.
                    curve([(q.0 - q.1 * 0.06, across), (q.0 + up * high * 0.45 + P(0.03, 0, 0), across), (q.0 + up * high + P(-0.05, 0, 0), across)],
                          wide: [0.34, 0.24, 0.03], thick: [0.31, 0.21, 0.03])
                }
            }
        } else {        // Messy: short locks every way.
            for (theta, n) in [(Float(10), 3), (30, 7), (50, 10)] {
                for i in 0..<n {
                    let phi = Float(i) / Float(n) * 360 + theta * 2, turn = seed.next(-26, 26), out = seed.next(0.24, 0.38)
                    lock([(max(theta - 12, 0), phi, 0.10), (theta + 3, phi + turn * 0.6, out * 0.72), (theta + 17, phi + turn * 1.3, out)], wide: [0.18, 0.21, 0.03])
                }
            }
        }
        sidesAndBack(full: 0.8)
    }
}

/// Small, repeatable unevenness, so curls and messy locks are the same on every phone.
struct SeededCurls {
    var state: UInt64
    mutating func next(_ low: Float, _ high: Float) -> Float {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return low + (high - low) * Float((state >> 33) % 10000) / 10000
    }
}
