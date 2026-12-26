import Foundation
#if canImport(simd)
import simd
#endif

/// The body's triangles, in the figure's frame, standing in the `rest` pose: shirt, arms and hands, jeans, sneakers, and
/// the mark on the chest. Moved from there by the bones (`skinned`).
extension TinyPerson {

    /// The clothes and skin of the body as fields in the rest pose, which its triangles are laid on and its shading is
    /// worked out from.
    struct BodyFields {
        let person: Person
        let b: Float
        private static let sides: [ToyFigure.Side] = [.left, .right]

        /// The shirt's trunk (in the chest's frame): full at the hem, narrow at the shoulders.
        func trunk(_ p: P) -> Float {
            let up = shoulderUp + person.lift * 0.5
            let q = P(p.x / 0.86, p.y, p.z)
            var d = F.join(F.cone(q, [0, 0.02, 0], [0, up - 0.12, 0], 0.70 * b, 0.46 * b),
                           F.cone(q, [0, up - 0.12, -0.42], [0, up - 0.12, 0.42], 0.33 * b, 0.33 * b), 0.24)
            if person.look.shape == 1 { d = F.join(d, F.ellipsoid(p, [0.16, 0.22, 0], P(0.66, 0.56, 0.74) * b), 0.16) }
            if person.look.shape == 2 {
                d = F.join(d, F.cone(p, [0.02, up - 0.22, -0.42], [0.02, up - 0.22, 0.42], 0.42 * b, 0.42 * b), 0.14)
            }
            return d
        }
        func sleeve(_ p: P, _ side: ToyFigure.Side) -> Float {
            let j = rest[.upper(side)]
            return F.cone(p, j.position, j.point([0, -upperArm * 1.2, 0]), 0.28 * b, 0.35 * b)
        }
        /// Shirt and sleeves, one soft shape.
        func shirt(_ p: P) -> Float {
            let body = F.meet(trunk(p - rest.chest.position), -0.34 - (p.y - hipY), 0.06)
            return F.join(body, min(sleeve(p, .left), sleeve(p, .right)), 0.18)
        }
        func arm(_ p: P, _ side: ToyFigure.Side) -> Float {
            let u = rest[.upper(side)], f = rest[.fore(side)]
            let wrist = f.point([0, -foreArm + 0.20, 0])
            return min(F.cone(p, u.point([0, -0.3, 0]), f.position, 0.205 * b, 0.20 * b),
                       F.cone(p, f.position, wrist, 0.20 * b, 0.165 * b))
        }
        /// A mitten of a hand, its fingers a little curled, in the forearm's frame.
        static func hand(_ p: P, thumb s: Float) -> Float {
            let q = p - P(0, -foreArm, 0)
            var d = F.ellipsoid(q, [0, 0.03, 0], [0.165, 0.22, 0.21])
            d = F.join(d, F.cone(q, [0.02, -0.10, -0.075], [0.085, -0.21, -0.065], 0.115, 0.095), 0.09)
            d = F.join(d, F.cone(q, [0.02, -0.10, 0.075], [0.085, -0.21, 0.065], 0.115, 0.095), 0.06)
            return F.join(d, F.cone(q, [0.05, 0.05, -s * 0.15], [0.16, -0.10, -s * 0.25], 0.085, 0.075), 0.07)
        }
        func leg(_ p: P, _ side: ToyFigure.Side) -> Float {
            let t = rest[.thigh(side)], s = rest[.shin(side)]
            return min(F.cone(p, t.position, s.position, 0.34 * b, 0.315 * b),
                       F.cone(p, s.position, s.point([0, -shin - 0.1, 0]), 0.315 * b, 0.33 * b))
        }
        func jeans(_ p: P) -> Float {
            let pelvis = F.ellipsoid(p, rest.hips.position + P(0, -0.10, 0), P(0.52, 0.40, 0.62) * b)
            return F.join(pelvis, min(leg(p, .left), leg(p, .right)), 0.14)
        }
        /// The upper of a shoe, in the foot's frame.
        static func shoe(_ p: P) -> Float {
            let ground = -ankleY
            let back = F.join(F.ellipsoid(p, [-0.06, ground + 0.24, 0], [0.37, 0.30, 0.30]),
                              F.cone(p, [-0.02, ground + 0.2, 0], [-0.04, ground + 0.44, 0], 0.28, 0.25), 0.10)
            let all = F.join(F.ellipsoid(p, [0.40, ground + 0.20, 0], [0.42, 0.25, 0.335]), back, 0.16)
            return F.meet(all, ground + 0.07 - p.y, 0.05)
        }
        func foot(_ p: P, _ side: ToyFigure.Side) -> Float { Self.shoe(p - rest[.foot(side)].position) }

        /// All of it with the head and the ground, for shading.
        func everything(_ p: P) -> Float {
            var d = min(shirt(p), min(p.y, F.ellipsoid(p, [0, hipY + neckUp + headUp + person.lift, 0], person.headHalf)))
            if p.y < hipY + 0.5 { d = min(d, jeans(p)) }
            for side in Self.sides {
                if p.y < 1 { d = min(d, foot(p, side)) }
                d = min(d, arm(p, side))
                let f = rest[.fore(side)]
                d = min(d, simd_distance(p, f.point([0, -foreArm, 0])) - 0.22)
            }
            return d
        }
    }

    /// The body of `person`.
    static func body(_ person: Person, _ detail: Detail) -> TinyMesh {
        var m = TinyMesh()
        let f = BodyFields(person: person, b: person.girth), b = f.b
        let chest = rest.chest.position, X = P(1, 0, 0), Z = P(0, 0, 1)
        let up = shoulderUp + person.lift * 0.5
        let toChest = TinyMesh.Bind.to(.chest)

        // The shirt's trunk, turned in at the hem and closed at the collar.
        let heights: [Float] = detail == .close
            ? [-0.30, -0.18, -0.06, 0.06, 0.20, 0.36, 0.54, 0.72, 0.86, 0.98, 1.08, 1.17]
            : [-0.30, -0.12, 0.06, 0.26, 0.50, 0.74, 0.92, 1.06, 1.16]
        let girth: (Float) -> Float = { y in 0.70 + (0.46 - 0.70) * min(max(y / 1.0, 0), 1) }
        let armpit: Float = person.look.shape == 2 ? 0.14 : 0.03
        let rings = heights.map { h -> TinyMesh.Ring in
            let y = h > 0.5 ? h + person.lift * 0.5 : h
            // Under the arms it stays in, or a raised arm would leave the shoulder's underside standing out.
            return TinyMesh.Ring(c: chest + P(0, y, 0), u: X, v: Z, r: SIMD2(girth(h) * 0.86, girth(h) * 1.0) * b,
                                 grow: h < 0.6 ? 0.30 : h < 0.9 ? armpit : armpit + 0.09)
        }
        let trunk: TinyField.Field = { f.trunk($0 - chest) }
        // Its hem stays with the hips, so a lean or a turn of the chest never lifts it off the jeans.
        let onHips = TinyMesh.Bind(a: .chest, b: .hips) { 0.15 + 0.85 * TinyField.ease(-0.25, 0.40, $0.y - chest.y) }
        m.loft(rings, sides: detail(28, 18), .shirt, onHips, field: trunk, shading: f.shirt, capEnd: true)
        for (k, h) in heights.enumerated() where (0.45...0.85).contains(h) {
            for i in (k * detail(28, 18))..<((k + 1) * detail(28, 18)) {
                let out = m.positions[i] - rings[k].c
                m.normals[i] = simd_normalize(m.normals[i] * P(1, 0.3, 1) + simd_normalize(out))
            }
        }
        m.face()

        // The ribbed band at the hem.
        let hem = detail(80, 18)
        let hemPoints = around(hem) { a in
            let d = X * cos(a) + Z * sin(a), c = chest + P(0, -0.27, 0)
            return (c + d * (TinyField.reach(trunk, from: c, along: d, most: 1.4) + 0.02), d)
        }
        m.cord(hemPoints.map(\.0), out: hemPoints.map(\.1), tube: [0.07, 0.085], sides: detail(6, 5), closed: true,
               ribs: detail == .close ? 0.012 : 0, .trim, onHips)
        // The collar.
        let neck = chest + P(0.02, up + 0.155, 0)
        let collar = around(detail(22, 14)) { a in
            let d = X * cos(a) + Z * sin(a)
            return (neck + P(cos(a) * 0.335, -0.045 * cos(a), sin(a) * 0.365) * (0.5 + 0.5 * b), d)
        }
        m.cord(collar.map(\.0), out: collar.map(\.1), tube: [0.07, 0.075], sides: detail(8, 5), closed: true, .trim, toChest)
        m.loft([TinyMesh.Ring(c: chest + P(0, up + 0.02, 0), u: X, v: Z, r: [0.29, 0.30]),
                TinyMesh.Ring(c: chest + P(0, neckUp + person.lift + 0.28, 0), u: X, v: Z, r: [0.29, 0.30])],
               sides: detail(14, 10), .skin, toChest)

        for side in [ToyFigure.Side.left, .right] { arm(&m, f, side, detail) }
        if !person.isSeated {
            jeans(&m, f, detail)
            for side in [ToyFigure.Side.left, .right] { foot(&m, f, side, detail) }
        }
        if person.band { chestBand(&m, trunk, chest, most: { d in simd_length(d * P(0.86, 0, 1)) * girth(0.7) * b + armpit }, detail) }
        if let mark = person.mark { chestMark(&m, trunk, chest, mark, detail) }
        m.shade(by: f.everything, face: { _ in .zero })
        return m
    }

    /// `n` points round a shape, with the way out at each.
    private static func around(_ n: Int, _ at: (Float) -> (P, P)) -> [(P, P)] {
        (0..<n).map { at(Float($0) / Float(n) * 2 * .pi) }
    }

    private static func arm(_ m: inout TinyMesh, _ f: BodyFields, _ side: ToyFigure.Side, _ detail: Detail) {
        let b = f.b, upper = rest[.upper(side)], fore = rest[.fore(side)], s = side.sign
        let u = upper.rotation.act([1, 0, 0]), v = upper.rotation.act([0, 0, 1])
        let along = { (d: Float) in upper.point([0, -d, 0]) }
        // The sleeve: a round shoulder inside the shirt's, turning with the arm, so it closes over in every pose.
        let hang = TinyMesh.Bind(a: .upper(side), b: .chest) {
            0.88 + 0.12 * TinyField.ease(-0.05, 0.30, simd_dot($0 - upper.position, along(1) - upper.position))
        }
        let end = upperArm * 0.80, round = 0.27 * b, first = m.positions.count
        let size = { (d: Float) in round + (0.335 * b - round) * TinyField.ease(0, end, d) }
        let caps: [Float] = detail == .close ? [80, 58, 36, 17] : [72, 38]
        let steps: [Float] = detail == .close ? [0, 0.15, 0.30, 0.45, end] : [0, 0.30, end]
        m.loft(caps.map { a in
            let t = TinyField.radians(a)
            return TinyMesh.Ring(c: along(-sin(t) * round), u: u, v: v, r: SIMD2(repeating: cos(t) * round))
        } + steps.map { TinyMesh.Ring(c: along($0), u: u, v: v, r: SIMD2(repeating: size($0))) }
            + [TinyMesh.Ring(c: along(end - 0.05), u: u, v: v, r: SIMD2(repeating: 0.25 * b))],
               sides: detail(18, 12), .shirt, hang, capStart: true)
        // Closed inside, round the arm, for looking up a sleeve.
        let sides = detail(18, 12), rim = UInt32(m.positions.count - sides - 1), down = along(1) - along(0)
        let inside = (0..<sides).map { m.vertex(m.positions[Int(rim) + $0], down, .shirt, hang) }
        m.fan(m.vertex(along(end - 0.05), down, .shirt, hang), inside[0], count: sides, closed: true)
        // Where it comes out of the shirt the two shade as one soft shape.
        for i in first..<m.positions.count {
            let p = m.positions[i], apart = f.trunk(p - rest.chest.position)
            if apart < 0.10 { m.opens[i] = 0.85 }
            let t = TinyField.ease(0.20, 0, abs(apart))
            if t > 0 {
                let both = simd_normalize(m.normals[i] * (1 - t) + TinyField.normal(f.shirt, p) * t)
                if simd_dot(both, m.normals[i]) > 0.3 { m.normals[i] = both }
            }
        }
        let hem = around(detail(18, 12)) { a in
            let d = u * cos(a) + v * sin(a)
            return (along(end - 0.02) + d * 0.325 * b, d)
        }
        m.cord(hem.map(\.0), out: hem.map(\.1), tube: [0.05, 0.06], sides: detail(7, 5), closed: true, .trim, hang)

        // The arm, one tube bending at the elbow.
        let bend = TinyMesh.Bind(a: .fore(side), b: .upper(side)) {
            TinyField.ease(-0.17, 0.17, simd_dot($0 - fore.position, fore.point([0, -1, 0]) - fore.position))
        }
        let sleeved = f.person.look.undershirt > 0
        let reaches: [Float] = detail == .close ? [-0.42, -0.17, -0.08, 0, 0.08, 0.17, 0.32, 0.46, 0.56] : [-0.40, -0.13, 0, 0.13, 0.34, 0.56]
        let thick = { (d: Float) in (d < 0 ? 0.203 : 0.203 - 0.05 * d) * b + (sleeved ? 0.028 : 0) }
        m.loft(reaches.map { d in TinyMesh.Ring(c: fore.point([0, -d, 0]), u: u, v: v, r: SIMD2(repeating: thick(d))) },
               sides: detail(14, 9), sleeved ? .under : .skin, bend)
        let toFore = TinyMesh.Bind.to(.fore(side))
        if sleeved {
            let cuff = around(detail(14, 9)) { a in
                let d = u * cos(a) + v * sin(a)
                return (fore.point([0, -0.55, 0]) + d * (thick(0.55) - 0.01), d)
            }
            m.cord(cuff.map(\.0), out: cuff.map(\.1), tube: [0.04, 0.055], sides: 5, closed: true, .under, toFore)
        }
        // The hand: rays out from its middle to its skin, its poles at the wrist and the fingertips.
        let hand: TinyField.Field = { BodyFields.hand(fore.rotation.conjugate.act($0 - fore.position), thumb: s) }
        let c = fore.point([0.01, -foreArm - 0.02, 0])
        globe(&m, centre: c, turn: fore.rotation, field: hand, stacks: detail(12, 7), sides: detail(20, 11), .skin, toFore)
        m.loft([TinyMesh.Ring(c: fore.point([0, -0.50, 0]), u: u, v: v, r: SIMD2(repeating: 0.172 * b)),
                TinyMesh.Ring(c: fore.point([0, -0.66, 0]), u: u, v: v, r: [0.15, 0.17])],
               sides: detail(14, 9), .skin, toFore)
    }

    /// A closed skin found by looking out from `centre` every way, its poles along `turn`'s Y.
    static func globe(_ m: inout TinyMesh, centre: P, turn: Quat, field: TinyField.Field, stacks: Int, sides: Int,
                      _ swatch: Swatch, _ bind: TinyMesh.Bind) {
        func add(_ d: P) -> UInt32 {
            let dir = turn.act(d), p = centre + dir * TinyField.reach(field, from: centre, along: dir, most: 2)
            return m.vertex(p, TinyField.normal(field, p), swatch, bind)
        }
        let top = add([0, 1, 0])
        var last: UInt32?
        for k in 1..<stacks {
            let t = Float(k) / Float(stacks) * .pi, row = UInt32(m.positions.count)
            for i in 0..<sides {
                let a = Float(i) / Float(sides) * 2 * .pi
                _ = add([sin(t) * cos(a), cos(t), sin(t) * sin(a)])
            }
            if let last { m.strip(last, row, count: sides, closed: true) } else { m.fan(top, row, count: sides, closed: true) }
            last = row
        }
        if let last { m.fan(add([0, -1, 0]), last, count: sides, closed: true) }
    }

    private static func jeans(_ m: inout TinyMesh, _ f: BodyFields, _ detail: Detail) {
        let b = f.b, hips = rest.hips.position, X = P(1, 0, 0), Z = P(0, 0, 1), seat = m.positions.count
        m.loft([Float(0.16), 0, -0.16, -0.32, -0.44].map { y in
            TinyMesh.Ring(c: hips + P(0, y, 0), u: X, v: Z, r: SIMD2(0.5, 0.6) * b, grow: 0.12)
        }, sides: detail(22, 14), .trousers, .to(.hips), field: f.jeans, capEnd: true)
        // The seat is drawn in under the shirt: the two turn apart when the chest twists.
        let drawnIn = P(0.92, 1, 0.84)
        for i in seat..<m.positions.count {
            m.positions[i] = hips + (m.positions[i] - hips) * drawnIn
            m.normals[i] = simd_normalize(m.normals[i] / drawnIn)
        }
        for side in [ToyFigure.Side.left, .right] {
            let thighJoint = rest[.thigh(side)], shinJoint = rest[.shin(side)]
            let u = thighJoint.rotation.act([1, 0, 0]), v = thighJoint.rotation.act([0, 0, 1])
            let steps: [Float] = detail == .close ? [-0.52, -0.36, -0.18, -0.08, 0, 0.08, 0.18, 0.36, 0.56] : [-0.50, -0.22, -0.08, 0.08, 0.28, 0.56]
            // Down the leg from the hip: with the hips at the top, bending at the knee.
            let knee = TinyMesh.Bind(a: .shin(side), b: .thigh(side)) {
                TinyField.ease(-0.17, 0.17, simd_dot($0 - shinJoint.position, shinJoint.point([0, -1, 0]) - shinJoint.position))
            }
            let first = m.positions.count
            m.loft(steps.map { d in
                TinyMesh.Ring(c: shinJoint.point([0, -d, 0]), u: u, v: v, r: SIMD2(repeating: 0.325 * b), grow: 0.10)
            }, sides: detail(16, 10), .trousers, knee, field: { f.leg($0, side) }, shading: f.jeans)
            // The top two rows follow the hips a little, so a raised knee keeps the seat of the jeans whole.
            for i in first..<(first + detail(16, 10) * 2) {
                m.bones[i] = [UInt8(Bone.thigh(side).rawValue), UInt8(Bone.hips.rawValue)]
                let isTop = i < first + detail(16, 10), d = isTop ? steps[0] : steps[1]
                m.weights[i] = isTop ? 0.55 : 0.85
                // And they are drawn in, so a leg set wide or a turn of the hips keeps them under the shirt.
                let c = shinJoint.point([0, -d, 0])
                m.positions[i] = c + (m.positions[i] - c) * (isTop ? 0.76 : 0.86)
                m.normals[i] = simd_normalize(m.normals[i] + simd_normalize(m.positions[i] - c) + thighJoint.rotation.act([0, 0.35, 0]))
            }
            let toShin = TinyMesh.Bind.to(.shin(side))
            let cuff = around(detail(18, 11)) { a in
                let d = u * cos(a) + v * sin(a)
                return (shinJoint.point([0, -0.54, 0]) + d * 0.315 * b, d)
            }
            m.cord(cuff.map(\.0), out: cuff.map(\.1), tube: [0.062, 0.085], sides: detail(8, 5), closed: true, .trousers, toShin)
            let ankle = rest[.foot(side)].position
            m.loft([TinyMesh.Ring(c: ankle + P(0, 0.22, 0), u: X, v: Z, r: SIMD2(repeating: 0.20)),
                    TinyMesh.Ring(c: ankle + P(0, -0.10, 0), u: X, v: Z, r: SIMD2(repeating: 0.21))],
                   sides: detail(14, 9), .sock, .to(.foot(side)))
        }
    }

    private static func foot(_ m: inout TinyMesh, _ f: BodyFields, _ side: ToyFigure.Side, _ detail: Detail) {
        let at = rest[.foot(side)].position, ground = at + P(0, -ankleY, 0), bind = TinyMesh.Bind.to(.foot(side))
        let upper: TinyField.Field = { BodyFields.shoe($0 - at) }
        let Y = P(0, 1, 0), Z = P(0, 0, 1), n = detail(20, 12)
        // The upper: rings along the shoe from the heel to the toe cap.
        let cut: Float = 0.60
        let steps: [Float] = detail == .close ? [-0.40, -0.34, -0.22, -0.06, 0.10, 0.24, 0.42, cut] : [-0.39, -0.28, -0.06, 0.14, 0.36, cut]
        m.loft(steps.map { x in TinyMesh.Ring(c: ground + P(x, 0.20, 0), u: Y, v: Z, r: [0.2, 0.2], grow: 0.4) },
               sides: n, .shoe, bind, field: upper, capStart: true)
        // The cap over the toes, a little proud of it.
        let toe: TinyField.Field = { upper($0) - 0.014 }
        m.loft([cut - 0.03, cut, 0.69, 0.76, 0.80]
               .map { x in
            TinyMesh.Ring(c: ground + P(x, 0.20, 0), u: Y, v: Z, r: [0.2, 0.2], grow: 0.4)
        }, sides: n, .sole, bind, field: toe, capEnd: true)
        // The sole: one outline round the whole shoe, rounded over at its edge.
        let line = around(detail(30, 18)) { a in
            let d = P(cos(a), 0, sin(a)), c = P(0.18, 0, 0)
            // Out from the middle to the wider of the toe's oval and the heel's.
            func oval(_ m: P, _ r: SIMD2<Float>) -> Float {
                var t: Float = 0
                for _ in 0..<24 {
                    let q = c + d * t - m, v = (SIMD2(q.x, q.z) / r)
                    let gap = (simd_length(v) - 1) * min(r.x, r.y)
                    if gap > -0.002 { break }
                    t -= gap
                }
                return t
            }
            let t = max(oval([0.40, 0, 0], [0.47, 0.375]), oval([-0.07, 0, 0], [0.38, 0.335]))
            return (c + d * t, d)
        }
        // Softened where the two ovals meet at the waist of the shoe.
        let soft = line.indices.map { i in
            let k = line.count
            return (line[(i + k - 1) % k].0 + line[i].0 * 2 + line[(i + 1) % k].0) / 4
        }
        var rows: [UInt32] = []
        for (inset, y, tilt) in [(Float(0.10), Float(0.0), Float(-1)), (0.015, 0.012, -0.5), (0, 0.075, 0), (0.02, 0.135, 0.5), (0.10, 0.155, 1)] {
            rows.append(UInt32(m.positions.count))
            for (q, l) in zip(soft, line) {
                let out = l.1
                m.vertex(ground + q - out * inset + P(0, y, 0),
                         simd_normalize(out * (1 - abs(tilt) * 0.999) + Y * tilt), .sole, bind)
            }
        }
        for k in 0..<(rows.count - 1) { m.strip(rows[k], rows[k + 1], count: line.count, closed: true) }
        m.fan(m.vertex(ground + P(0.18, 0, 0), -Y, .sole, bind), rows[0], count: line.count, closed: true)
        guard detail == .close else { return }
        for x in [Float(0.17), 0.29] {
            let points = [Float(-0.15), -0.08, 0, 0.08, 0.15].map { z -> P in
                let c = ground + P(x, 0.2, z), d = simd_normalize(P(0.18, 1, z * 0.9))
                return c + d * TinyField.reach(upper, from: c, along: d, most: 0.6)
            }
            m.strand(points, out: points.map { TinyField.normal(upper, $0) },
                     sizes: [[0.02, 0.012], [0.034, 0.022], [0.036, 0.024], [0.034, 0.022], [0.02, 0.012]], sides: 6, .cream, bind)
        }
    }

    /// A team's band round the shirt.
    private static func chestBand(_ m: inout TinyMesh, _ trunk: TinyField.Field, _ chest: P, most: (P) -> Float, _ detail: Detail) {
        let n = detail(28, 18)
        var rows: [UInt32] = []
        for (y, out) in [(Float(0.40), Float(-0.01)), (0.40, 0.022), (0.70, 0.022), (0.70, -0.01)] {
            rows.append(UInt32(m.positions.count))
            for i in 0..<n {
                let a = Float(i) / Float(n) * 2 * .pi, d = P(cos(a), 0, sin(a)), c = chest + P(0, y, 0)
                var far = TinyField.reach(trunk, from: c, along: d, most: 1.4)
                if y > 0.6 { far = min(far, most(d)) }
                let p = c + d * far, normal = simd_normalize(TinyField.normal(trunk, p) * P(1, y > 0.6 ? 0 : 1, 1))
                m.vertex(p + normal * out, normal, .cream, .to(.chest))
            }
        }
        for k in 0..<3 { m.strip(rows[k], rows[k + 1], count: n, closed: true) }
    }

    /// The outline of a player's mark (`PlayerTint.markSymbol`'s eight shapes), about 1 out from its middle: across and up.
    static func markOutline(_ mark: Int) -> [SIMD2<Float>] {
        func polygon(_ corners: [SIMD2<Float>], _ per: Int) -> [SIMD2<Float>] {
            corners.indices.flatMap { i in
                (0..<per).map { corners[i] + (corners[(i + 1) % corners.count] - corners[i]) * (Float($0) / Float(per)) }
            }
        }
        func wheel(_ n: Int, _ r: (Int) -> Float) -> [SIMD2<Float>] {
            (0..<n).map { i in
                let a = Float(i) / Float(n) * 2 * .pi
                return SIMD2(sin(a), cos(a)) * r(i)
            }
        }
        switch mark % 8 {
        case 1: return polygon([[-0.8, 0.8], [0.8, 0.8], [0.8, -0.8], [-0.8, -0.8]], 4)
        case 2: return polygon([[0, 0.98], [0.98, -0.72], [-0.98, -0.72]], 6)
        case 3: return polygon([[0, 1.1], [0.86, 0], [0, -1.1], [-0.86, 0]], 4)
        case 4: return polygon(wheel(10) { $0 % 2 == 0 ? 1.12 : 0.52 }, 2)
        case 5: return polygon(wheel(6) { _ in 1 }, 3)
        case 6: return wheel(32) { $0 % 4 < 2 ? 1 : 0.88 }
        case 7:
            return (0..<28).map { i in
                let t = Float(i) / 28 * 2 * .pi, s = sin(t)
                return SIMD2(16 * s * s * s, 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t) + 1.6) * 0.062
            }
        default: return wheel(24) { _ in 0.92 }
        }
    }

    /// The player's mark, sewn on the chest.
    private static func chestMark(_ m: inout TinyMesh, _ trunk: TinyField.Field, _ chest: P, _ mark: Int, _ detail: Detail) {
        let line = markOutline(mark), size: Float = 0.255, bind = TinyMesh.Bind.to(.chest)
        func on(_ q: SIMD2<Float>, _ lift: Float) -> (P, P) {
            let c = chest + P(0, 0.62 + q.y * size, -q.x * size), p = c + P(1, 0, 0) * TinyField.reach(trunk, from: c, along: [1, 0, 0], most: 1.4)
            let n = TinyField.normal(trunk, p)
            return (p + n * lift, n)
        }
        var rows: [UInt32] = []
        for (k, lift) in [(Float(0.55), Float(0.024)), (0.96, 0.024), (1, 0.014), (1, -0.01)] {
            rows.append(UInt32(m.positions.count))
            for q in line {
                let (p, n) = on(q * k, lift)
                m.vertex(p, n, .cream, bind)
            }
        }
        for k in 0..<3 { m.strip(rows[k], rows[k + 1], count: line.count, closed: true) }
        let middle = on(.zero, 0.024)
        m.fan(m.vertex(middle.0, middle.1, .cream, bind), rows[0], count: line.count, closed: true)
    }
}
