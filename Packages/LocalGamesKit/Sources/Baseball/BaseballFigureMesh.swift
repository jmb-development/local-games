import Foundation
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// Spoon Ball's toy person as meshes: every part (`Part`) of `SpoonBallFigure`, grouped by the joint that moves it
/// into one mesh per joint (`Model`), and those meshes' triangles (`mesh`). Platform-free, so what the scene draws
/// is counted and checked on Linux (`BaseballFigureMeshTests`); `SpoonBallFigureLook` only hands the triangles to
/// RealityKit.
///
/// One figure is ten draws: chest (torso, and the Basils' band), head (face, eyes, cap), two sleeves, two forearms
/// (the glove one with the oven mitt when the figure fields), two thighs, two shins (with their shoes). Every
/// part of a team's figure shares one material, a toy-paint palette texture (`Swatch`): a part's vertices all
/// sample the middle of its colour's cell, so a joint's parts in several colours are still one draw. Only the
/// chest and the head cast shadows (the soft contact shadow grounds the feet), so the shadow pass adds two draws a
/// figure, not one for every eye and shoe.
extension SpoonBallFigure {
    // MARK: The palette

    /// The colours a figure is painted in: the cells, left to right, of its team's palette texture.
    public enum Swatch: Int, CaseIterable, Sendable {
        /// The team colour (torso, sleeves, cap's crown) and its deep colour (legs, brim).
        case paint, deep
        case skin
        /// Shoes and eyes.
        case rubber
        /// The Basils' band.
        case cream
        /// The oven mitt and its cuff.
        case linen, cuff
    }

    /// How many cells across the palette texture (one spare).
    public static let paletteCells = 8

    /// The horizontal texture coordinate of the middle of `swatch`'s cell (every vertex of a part samples there,
    /// so neither filtering nor mipmaps can bleed a neighbour's colour in).
    public static func paletteU(_ swatch: Swatch) -> Float { (Float(swatch.rawValue) + 0.5) / Float(paletteCells) }

    /// The swatch whose cell holds texture coordinate `u`.
    public static func swatch(u: Float) -> Swatch? {
        Swatch(rawValue: Int((u * Float(paletteCells)).rounded(.down)))
    }

    // MARK: Parts

    /// A part's shape: a box with rounded edges (`corner`, at most its smallest half-size), a ball (an ellipsoid
    /// with the part's half-sizes) or an upright cylinder.
    public enum Shape: Sendable, Equatable {
        case box(corner: Float)
        case ball
        case cylinder
    }

    /// One part, in its joint's frame: its shape, colour, middle, half-sizes and turn, and how finely it is cut
    /// (a box's rounded edges in `detail` steps; a ball's or cylinder's `detail` slices round, a multiple of four).
    public struct Part: Sendable, Equatable {
        public var name: String
        public var shape: Shape
        public var swatch: Swatch
        public var centre: SIMD3<Float>
        public var half: SIMD3<Float>
        public var turn: Quat = .identity
        public var detail: Int

        public init(_ name: String, _ shape: Shape, _ swatch: Swatch, at centre: SIMD3<Float>, half: SIMD3<Float>,
                    turn: Quat = .identity, detail: Int) {
            self.name = name
            self.shape = shape
            self.swatch = swatch
            self.centre = centre
            self.half = half
            self.turn = turn
            self.detail = detail
        }
    }

    /// When a model shows: always, or only with the mitt off or on (the glove forearm has both, one drawn at a
    /// time; `SpoonBallFigureRig.showMitt`).
    public enum Showing: Sendable, Equatable {
        case always, bare, mitt
    }

    /// One mesh: the parts one joint moves, drawn together.
    public struct Model: Sendable, Equatable {
        public var name: String
        /// The joint it hangs from (`SpoonBallFigureRig`'s names: "chest", "head", "upperLeft", "foreLeft", ...).
        public var joint: String
        public var parts: [Part]
        public var castsShadow: Bool
        public var showing: Showing
    }

    /// The figure's models: a Basil's with `band`, the oven mitt on `glove`'s forearm (a second model of that
    /// forearm, shown instead of the bare one while the figure fields).
    public static func models(band: Bool, glove: Side) -> [Model] {
        // A rounded rod `length` long between its round ends' middles, hanging down -Y from its joint.
        func rod(_ name: String, _ swatch: Swatch, length: Float, radius: Float) -> Part {
            Part(name, .box(corner: radius * 0.96), swatch, at: [0, -length / 2, 0],
                 half: [radius, length / 2 + radius, radius], detail: 2)
        }

        var chest = [Part("torso", .box(corner: 0.42), .paint, at: [0, (torsoTop + torsoBottom) / 2, 0],
                          half: [torsoDepth / 2, (torsoTop - torsoBottom) / 2, torsoWidth / 2], detail: 3)]
        if band {
            chest.append(Part("band", .box(corner: bandCorner), .cream, at: [0, bandMiddle, 0],
                              half: [(torsoDepth + bandProud * 2) / 2, bandHeight / 2, (torsoWidth + bandProud * 2) / 2],
                              detail: 2))
        }

        var head = [Part("face", .ball, .skin, at: [0, headUp, 0], half: SIMD3(repeating: headRadius), detail: 20)]
        for side in [Side.left, .right] {
            head.append(Part("eye", .ball, .rubber, at: [eye.x, headUp + eye.y, side.sign * eye.z],
                             half: SIMD3(repeating: eyeRadius), detail: 8))
        }
        head.append(Part("crown", .ball, .paint, at: [0, headUp + crownLift, 0], half: crownHalf, detail: 20))
        head.append(Part("brim", .box(corner: brimSize.y * 0.45), .deep, at: [brimCentre.x, headUp + brimCentre.y, 0],
                         half: brimSize / 2, turn: Quat(angle: -brimDip, axis: [0, 0, 1]), detail: 2))

        var all = [Model(name: "chestModel", joint: "chest", parts: chest, castsShadow: true, showing: .always),
                   Model(name: "headModel", joint: "head", parts: head, castsShadow: true, showing: .always)]
        for (side, name) in [(Side.left, "Left"), (.right, "Right")] {
            all.append(Model(name: "sleeve\(name)", joint: "upper\(name)",
                             parts: [rod("sleeve", .paint, length: upperArm, radius: armRadius)],
                             castsShadow: false, showing: .always))
            let forearm = rod("forearm", .skin, length: foreArm, radius: handRadius)
            all.append(Model(name: side == glove ? "bareForearm" : "forearm\(name)", joint: "fore\(name)",
                             parts: [forearm], castsShadow: false,
                             showing: side == glove ? .bare : .always))
            if side == glove {
                all.append(Model(name: "mitt", joint: "fore\(name)", parts: [forearm] + mitt(side: side),
                                 castsShadow: false, showing: .mitt))
            }
        }
        for name in ["Left", "Right"] {
            all.append(Model(name: "thigh\(name)", joint: "thigh\(name)",
                             parts: [rod("thigh", .deep, length: thigh, radius: legRadius)],
                             castsShadow: false, showing: .always))
            all.append(Model(name: "shin\(name)", joint: "shin\(name)",
                             parts: [rod("shin", .deep, length: shin, radius: legRadius),
                                     Part("shoe", .box(corner: 0.15), .rubber, at: [shoeAhead, -shin - 0.12, 0],
                                          half: shoe / 2, detail: 2)],
                             castsShadow: false, showing: .always))
        }
        return all
    }

    /// How far the Basils' band stands out from the torso on every side.
    public static let bandProud: Float = 0.04

    /// A fielder's oven mitt in the glove forearm's frame (`mittCentre`): a linen palm over the hand, a thumb on
    /// the inside (toward the body's middle), a blue cuff round the wrist.
    private static func mitt(side: Side) -> [Part] {
        [Part("palm", .ball, .linen, at: mittCentre, half: mittHalf, detail: 12),
         Part("thumb", .ball, .linen, at: [thumbCentre.x, thumbCentre.y, -side.sign * thumbCentre.z], half: thumbHalf,
              detail: 8),
         Part("cuff", .cylinder, .cuff, at: [0, cuffAt, 0], half: [cuffRadius, cuffHeight / 2, cuffRadius], detail: 16)]
    }

    /// How many models a figure draws at once (the glove forearm's two count once).
    public static func drawn(_ models: [Model], mitt: Bool) -> Int {
        models.filter { $0.showing == .always || $0.showing == (mitt ? .mitt : .bare) }.count
    }

    // MARK: Triangles

    /// Triangles: positions, normals and texture coordinates per vertex, three indices a triangle, front faces
    /// counter-clockwise seen from outside.
    public struct Mesh: Sendable {
        public var positions: [SIMD3<Float>] = []
        public var normals: [SIMD3<Float>] = []
        public var uvs: [SIMD2<Float>] = []
        public var indices: [UInt32] = []

        public init() {}

        public var triangles: Int { indices.count / 3 }

        mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: SIMD2<Float>) {
            positions.append(p)
            normals.append(n)
            uvs.append(uv)
        }
    }

    /// A model's parts as one mesh, in its joint's frame.
    public static func mesh(_ model: Model) -> Mesh {
        var m = Mesh()
        for part in model.parts { add(part, to: &m) }
        return m
    }

    private static func add(_ part: Part, to m: inout Mesh) {
        let uv = SIMD2<Float>(paletteU(part.swatch), 0.5)
        let place = { (p: SIMD3<Float>) in part.centre + part.turn.act(p) }
        switch part.shape {
        case .box(let corner):
            roundedBox(half: part.half, corner: corner, steps: max(part.detail, 1), uv: uv, place: place,
                       turn: part.turn, into: &m)
        case .ball:
            ellipsoid(half: part.half, slices: max(part.detail / 4, 1) * 4, uv: uv, place: place, turn: part.turn, into: &m)
        case .cylinder:
            cylinder(half: part.half, slices: max(part.detail / 4, 1) * 4, uv: uv, place: place, turn: part.turn, into: &m)
        }
    }

    /// A box with rounded edges: each face of a grid that is finer near the edges, every point pushed out from the
    /// inner box (the box shrunk by `corner`) to `corner` away from it, so the edges and corners are round and the
    /// faces flat. The normal is the direction it was pushed.
    private static func roundedBox(half: SIMD3<Float>, corner: Float, steps: Int, uv: SIMD2<Float>,
                                   place: (SIMD3<Float>) -> SIMD3<Float>, turn: Quat, into m: inout Mesh) {
        let r = max(min(corner, half.x, half.y, half.z), 0.001)
        let inner = half - SIMD3(repeating: r)
        func stops(_ h: Float) -> [Float] {
            var out: [Float] = []
            for i in 0...steps { out.append(-h + r * Float(i) / Float(steps)) }
            for i in 0...steps { out.append(h - r + r * Float(i) / Float(steps)) }
            return out
        }
        for axis in 0..<3 {
            for sign in [Float(-1), 1] {
                let u = (axis + 1) % 3, v = (axis + 2) % 3
                let us = stops(half[u]), vs = stops(half[v])
                let base = UInt32(m.positions.count)
                for a in us {
                    for b in vs {
                        var p = SIMD3<Float>(repeating: 0)
                        p[axis] = sign * half[axis]
                        p[u] = a
                        p[v] = b
                        let core = p.clamped(lowerBound: -inner, upperBound: inner)
                        let n = simd_normalize(p - core)
                        m.vertex(place(core + r * n), turn.act(n), uv)
                    }
                }
                let count = UInt32(vs.count)
                for i in 0..<UInt32(us.count - 1) {
                    for j in 0..<UInt32(vs.count - 1) {
                        let p00 = base + i * count + j, p10 = p00 + count, p01 = p00 + 1, p11 = p10 + 1
                        // u then v turns about +axis, so this way round faces out on the + face.
                        m.indices += sign > 0 ? [p00, p10, p01, p10, p11, p01] : [p00, p01, p10, p10, p01, p11]
                    }
                }
            }
        }
    }

    /// An ellipsoid with half-sizes `half`, cut in `slices` round (a multiple of four, so it reaches its
    /// half-sizes) and half as many from top to bottom.
    private static func ellipsoid(half: SIMD3<Float>, slices: Int, uv: SIMD2<Float>,
                                  place: (SIMD3<Float>) -> SIMD3<Float>, turn: Quat, into m: inout Mesh) {
        let stacks = slices / 2
        let base = UInt32(m.positions.count)
        for i in 0...stacks {
            let theta = Float.pi * Float(i) / Float(stacks)
            for j in 0...slices {
                let phi = 2 * Float.pi * Float(j) / Float(slices)
                let s = SIMD3<Float>(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
                m.vertex(place(s * half), turn.act(simd_normalize(s / half)), uv)
            }
        }
        let row = UInt32(slices + 1)
        for i in 0..<UInt32(stacks) {
            for j in 0..<UInt32(slices) {
                let a = base + i * row + j, b = a + row, c = a + 1, d = b + 1
                // At the poles one of the two triangles has no area (two corners on the pole): left out.
                if i > 0 { m.indices += [a, c, b] }
                if i < UInt32(stacks) - 1 { m.indices += [c, d, b] }
            }
        }
    }

    /// An upright cylinder with flat ends: radius `half.x`, `2 * half.y` tall, cut in `slices` round (a multiple
    /// of four).
    private static func cylinder(half: SIMD3<Float>, slices: Int, uv: SIMD2<Float>,
                                 place: (SIMD3<Float>) -> SIMD3<Float>, turn: Quat, into m: inout Mesh) {
        func round(_ j: Int) -> SIMD3<Float> {
            let phi = 2 * Float.pi * Float(j) / Float(slices)
            return SIMD3(cos(phi), 0, sin(phi))
        }
        let side = UInt32(m.positions.count)
        for j in 0...slices {
            let n = round(j)
            m.vertex(place(SIMD3(n.x * half.x, half.y, n.z * half.z)), turn.act(n), uv)
            m.vertex(place(SIMD3(n.x * half.x, -half.y, n.z * half.z)), turn.act(n), uv)
        }
        for j in 0..<UInt32(slices) {
            let a = side + 2 * j, b = a + 1, c = a + 2, d = a + 3
            m.indices += [a, c, b, c, d, b]
        }
        for top in [true, false] {
            let y: Float = top ? half.y : -half.y
            let n = turn.act([0, top ? 1 : -1, 0])
            let middle = UInt32(m.positions.count)
            m.vertex(place([0, y, 0]), n, uv)
            for j in 0...slices {
                let r = round(j)
                m.vertex(place(SIMD3(r.x * half.x, y, r.z * half.z)), n, uv)
            }
            for j in 0..<UInt32(slices) {
                let a = middle + 1 + j, b = a + 1
                m.indices += top ? [middle, b, a] : [middle, a, b]
            }
        }
    }
}

extension SpoonBallPieces {
    /// The team ring as one flat mesh (one draw): the deep band down the middle of the wider chalk edge, which
    /// shows either side of it. Texture coordinates pick a two-cell palette: the chalk in the left half, the
    /// team's deep colour in the right.
    public static func teamRingMesh(segments: Int = 48) -> SpoonBallFigure.Mesh {
        var m = SpoonBallFigure.Mesh()
        let r = teamRingRadius
        let strips: [(Float, Float, Float)] = [
            (r - teamRingEdge / 2, r - teamRingWidth / 2, teamRingChalkU),
            (r - teamRingWidth / 2, r + teamRingWidth / 2, teamRingDeepU),
            (r + teamRingWidth / 2, r + teamRingEdge / 2, teamRingChalkU),
        ]
        for (inner, outer, u) in strips {
            let base = UInt32(m.positions.count)
            for i in 0...segments {
                let a = 2 * Float.pi * Float(i) / Float(segments)
                let c = cos(a), s = sin(a)
                m.vertex([c * inner, 0, s * inner], [0, 1, 0], [u, 0.5])
                m.vertex([c * outer, 0, s * outer], [0, 1, 0], [u, 0.5])
            }
            for i in 0..<UInt32(segments) {
                let a = base + 2 * i
                m.indices += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
            }
        }
        return m
    }

    /// The team ring's two cells: chalk on the left half of its texture, the team's deep colour on the right.
    public static let teamRingChalkU: Float = 0.25
    public static let teamRingDeepU: Float = 0.75
}
