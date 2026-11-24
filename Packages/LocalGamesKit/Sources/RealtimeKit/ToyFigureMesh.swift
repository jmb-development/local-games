import Foundation
#if canImport(simd)
import simd
#endif

/// The toy person as meshes: every part (`Part`) of `ToyFigure`, grouped by the joint that moves it into one mesh
/// per joint (`Model`), and those meshes' triangles (`mesh`). Platform-free, so what a scene draws is counted and
/// checked on Linux (`ToyFigureMeshTests`); `ToyFigureLook` (AppUI) only hands the triangles to RealityKit.
///
/// One figure is twelve draws: chest (torso, and the optional band), head (face, eyes, and the cap if it wears one),
/// two sleeves, two forearms (the mitt hand's with the oven mitt while it shows), two thighs, two shins and two
/// feet (the shoes, turned at the ankle). Every part of a figure shares one material, a toy-paint palette texture (`Swatch`, coloured by
/// `ToyFigurePalette` in AppUI): a part's vertices all sample the middle of its colour's cell, so a joint's parts in
/// several colours are still one draw. Only the chest and the head cast shadows (the soft contact shadow grounds
/// the feet), so the shadow pass adds two draws a figure, not one for every eye and shoe.
extension ToyFigure {
    // MARK: The palette

    /// The colours a figure is painted in: the cells, left to right, of its palette texture (`ToyFigurePalette`).
    public enum Swatch: Int, CaseIterable, Sendable {
        /// The team colour (torso, sleeves, cap's crown) and its deep colour (legs, brim).
        case paint, deep
        case skin
        /// Shoes and eyes.
        case rubber
        /// The torso's band.
        case cream
        /// The oven mitt and its cuff.
        case linen, cuff
        /// A person's own colours (`models(_:person:)`, only in the figure's atlas, `Atlas`): the hair, the look's
        /// own cap or beanie and its deeper band or brim (and headphone cups), and a crown's gold. Past the plain
        /// palette's eight cells, so a plain figure's palette is unchanged.
        case hair = 8, hat, hatDeep, gold
        /// The kit below the team's (also only in a person's atlas): an undershirt's sleeves, socks, a shoe's
        /// upper and its sole and toe. With none chosen these are painted the colour the part had before (skin,
        /// the legs' deep, rubber), so a look without them is the figure it always was.
        case under = 12, sock, shoe, sole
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
        /// A ball squarer for `square` under 1 (a superellipsoid; 1 is `ball`), only the triangles in `region`.
        case blob(square: Float, region: Region)
        /// A ring (a torus about its +Y) through the half-sizes' x and z, its tube `tube` thick, `arc` of it (radians,
        /// centred on its +X).
        case ring(tube: Float, arc: Float = 2 * .pi)
    }

    /// Which triangles of a `blob` are kept, by the direction from its middle to each one (in the sphere it is
    /// shaped from: +X ahead, +Y up): all, the front half (the painted face) or the back, a hairline (above a
    /// height that runs from `front` at the forehead through `side` at the ears to `back` at the nape), or above
    /// a height.
    public enum Region: Sendable, Equatable {
        case whole, front, back
        case hairline(front: Float, side: Float, back: Float)
        /// A hairline cut off at `top`: only what shows below a hat.
        case band(front: Float, side: Float, back: Float, top: Float)
        case above(Float)

        func keeps(_ d: SIMD3<Float>) -> Bool {
            switch self {
            case .whole: return true
            case .front: return d.x >= 0
            case .back: return d.x < 0
            case .hairline(let front, let side, let back):
                return d.y > (d.x >= 0 ? side + (front - side) * d.x : side + (back - side) * -d.x)
            case .band(let front, let side, let back, let top):
                return d.y < top && Region.hairline(front: front, side: side, back: back).keeps(d)
            case .above(let y): return d.y > y
            }
        }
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
        /// Painted from the atlas's face square (`Atlas.face`) instead of its swatch's cell: the head's front.
        public var painted = false

        public init(_ name: String, _ shape: Shape, _ swatch: Swatch, at centre: SIMD3<Float>, half: SIMD3<Float>,
                    turn: Quat = .identity, detail: Int, painted: Bool = false) {
            self.name = name
            self.shape = shape
            self.swatch = swatch
            self.centre = centre
            self.half = half
            self.turn = turn
            self.detail = detail
            self.painted = painted
        }
    }

    /// When a model shows: always, or only with the mitt off or on (the mitt forearm has both, one drawn at a
    /// time; `ToyFigureRig.showMitt`).
    public enum Showing: Sendable, Equatable {
        case always, bare, mitt
    }

    /// One mesh: the parts one joint moves, drawn together.
    public struct Model: Sendable, Equatable {
        public var name: String
        /// The joint it hangs from (`ToyFigureRig`'s names: "chest", "head", "upperLeft", "foreLeft", ...).
        public var joint: String
        public var parts: [Part]
        public var castsShadow: Bool
        public var showing: Showing
    }

    /// What a figure wears beyond its body: the team cap (crown and brim), a cream band round the torso (a team's
    /// non-colour cue), and an oven mitt on one hand (nil: bare hands). The mitt is a second model of that forearm,
    /// shown instead of the bare one while the mitt is on (`ToyFigureRig.showMitt`).
    public struct Outfit: Sendable, Hashable {
        public var cap: Bool
        public var band: Bool
        public var mitt: Side?

        public init(cap: Bool = true, band: Bool = false, mitt: Side? = nil) {
            self.cap = cap
            self.band = band
            self.mitt = mitt
        }
    }

    /// The figure's models in `outfit`.
    public static func models(_ outfit: Outfit) -> [Model] {
        let band = outfit.band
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
        if outfit.cap {
            head.append(Part("crown", .ball, .paint, at: [0, headUp + crownLift, 0], half: crownHalf, detail: 20))
            head.append(Part("brim", .box(corner: brimSize.y * 0.45), .deep, at: [brimCentre.x, headUp + brimCentre.y, 0],
                             half: brimSize / 2, turn: Quat(angle: -brimDip, axis: [0, 0, 1]), detail: 2))
        }

        var all = [Model(name: "chestModel", joint: "chest", parts: chest, castsShadow: true, showing: .always),
                   Model(name: "headModel", joint: "head", parts: head, castsShadow: true, showing: .always)]
        for (side, name) in [(Side.left, "Left"), (.right, "Right")] {
            all.append(Model(name: "sleeve\(name)", joint: "upper\(name)",
                             parts: [rod("sleeve", .paint, length: upperArm, radius: armRadius)],
                             castsShadow: false, showing: .always))
            let forearm = rod("forearm", .skin, length: foreArm, radius: handRadius)
            all.append(Model(name: side == outfit.mitt ? "bareForearm" : "forearm\(name)", joint: "fore\(name)",
                             parts: [forearm], castsShadow: false,
                             showing: side == outfit.mitt ? .bare : .always))
            if side == outfit.mitt {
                all.append(Model(name: "mitt", joint: "fore\(name)", parts: [forearm] + mittParts(side: side),
                                 castsShadow: false, showing: .mitt))
            }
        }
        for name in ["Left", "Right"] {
            all.append(Model(name: "thigh\(name)", joint: "thigh\(name)",
                             parts: [rod("thigh", .deep, length: thigh, radius: legRadius)],
                             castsShadow: false, showing: .always))
            all.append(Model(name: "shin\(name)", joint: "shin\(name)",
                             parts: [rod("shin", .deep, length: shin, radius: legRadius)],
                             castsShadow: false, showing: .always))
            all.append(Model(name: "foot\(name)", joint: "foot\(name)",
                             parts: [Part("shoe", .box(corner: shoeCorner), .rubber, at: [shoeAhead, -shoeDrop, 0],
                                          half: shoe / 2, detail: 2)],
                             castsShadow: false, showing: .always))
        }
        return all
    }

    /// How far the band stands out from the torso on every side.
    public static let bandProud: Float = 0.04

    /// The oven mitt in its forearm's frame (`mittCentre`): a rounded palm over the hand, about its size, with a
    /// raised lip round its face so it reads cupped toward the ball; a thumb lobe on the inside (toward the body's
    /// middle), tilted out; and a snug cuff wrapping the wrist and the lower forearm, the palm starting inside it.
    static func mittParts(side: Side) -> [Part] {
        let inside = -side.sign
        // Eight slices round each part (smooth-shaded, it reads round at the few points a mitt is drawn), so
        // the busiest person stays under the triangle budget.
        return [Part("palm", .ball, .linen, at: mittCentre, half: mittHalf, detail: 8),
                Part("lip", .ring(tube: mittLipTube), .linen, at: mittLipCentre,
                     half: [mittLipHalf.x, mittLipTube, mittLipHalf.y], turn: Quat(angle: .pi / 2, axis: [0, 0, 1]),
                     detail: 8),
                Part("thumb", .ball, .linen, at: [thumbCentre.x, thumbCentre.y, inside * thumbCentre.z],
                     half: thumbHalf, turn: Quat(angle: inside * 0.5, axis: [1, 0, 0]), detail: 8),
                Part("cuff", .cylinder, .cuff, at: [0, cuffAt, 0], half: [cuffRadius, cuffHeight / 2, cuffRadius],
                     detail: 8)]
    }

    /// How many models a figure draws at once (the mitt forearm's two count once).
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

        public mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: SIMD2<Float>) {
            positions.append(p)
            normals.append(n)
            uvs.append(uv)
        }
    }

    /// A model's parts as one mesh, in its joint's frame: sampling the plain palette strip, or, `atlas`, a
    /// person's atlas (`Atlas`: each swatch's cell, the painted parts the face square).
    public static func mesh(_ model: Model, atlas: Bool = false) -> Mesh {
        var m = Mesh()
        for part in model.parts { add(part, to: &m, atlas: atlas) }
        return m
    }

    /// An image-terms atlas point (v down) as a mesh texture coordinate (v up).
    static func meshUV(_ image: SIMD2<Float>) -> SIMD2<Float> { SIMD2(image.x, 1 - image.y) }

    private static func add(_ part: Part, to m: inout Mesh, atlas: Bool = false) {
        let uv = atlas ? meshUV(Atlas.cell(part.swatch)) : SIMD2<Float>(paletteU(part.swatch), 0.5)
        let place = { (p: SIMD3<Float>) in part.centre + part.turn.act(p) }
        switch part.shape {
        case .blob(let square, let region):
            let painted = atlas && part.painted
            blob(half: part.half, square: square, region: region, slices: max(part.detail / 4, 1) * 4,
                 uv: { painted ? meshUV(Atlas.face($0)) : uv }, place: place, turn: part.turn, into: &m)
        case .ring(let tube, let arc):
            ring(half: part.half, tube: tube, arc: arc, segments: max(part.detail, 4), uv: uv, place: place,
                 turn: part.turn, into: &m)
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

    /// An ellipsoid squared off by `square` (a superellipsoid: each coordinate of the unit sphere raised to `square`,
    /// keeping its sign; 1 is the plain ellipsoid), cut like `ellipsoid`, keeping only the triangles whose middle's
    /// direction `region` keeps. Each vertex's texture coordinate comes from its direction on the unit sphere
    /// (`uv`), so a painted face sits the same on every head shape.
    private static func blob(half: SIMD3<Float>, square: Float, region: Region, slices: Int,
                             uv: (SIMD3<Float>) -> SIMD2<Float>, place: (SIMD3<Float>) -> SIMD3<Float>, turn: Quat,
                             into m: inout Mesh) {
        let stacks = slices / 2
        let e = min(max(square, 0.3), 1)
        let base = UInt32(m.positions.count)
        var dirs: [SIMD3<Float>] = []
        func shaped(_ v: Float) -> Float { v == 0 ? 0 : (v < 0 ? -1 : 1) * pow(abs(v), e) }
        func slope(_ v: Float) -> Float { v == 0 ? 0 : (v < 0 ? -1 : 1) * pow(abs(v), 2 - e) }
        func direction(_ theta: Float, _ phi: Float) -> SIMD3<Float> {
            SIMD3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
        }
        // A hair shell or a hat follows its edge: each column runs from where the region starts to where it ends
        // (found by bisection), so the edge is a smooth line, not the grid's steps. The face and the scalp split
        // on a column of the grid, so they are cut from the plain grid.
        let fitted: Bool
        switch region {
        case .hairline, .band, .above: fitted = true
        default: fitted = false
        }
        func span(_ phi: Float) -> (Float, Float) { fitted ? regionSpan(region, phi: phi) : (0, .pi) }
        for j in 0...slices {
            let phi = 2 * Float.pi * Float(j) / Float(slices)
            let (top, bottom) = span(phi)
            for i in 0...stacks {
                let theta = top + (bottom - top) * Float(i) / Float(stacks)
                let s = direction(theta, phi)
                let p = SIMD3(shaped(s.x), shaped(s.y), shaped(s.z)) * half
                let n = SIMD3(slope(s.x), slope(s.y), slope(s.z)) / half
                let normal = simd_length(n) > 1e-6 ? simd_normalize(n) : s
                m.vertex(place(p), turn.act(normal), uv(s))
                dirs.append(s)
            }
        }
        // Vertices column by column (stacks + 1 a column).
        let col = UInt32(stacks + 1)
        func keep(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> Bool {
            if fitted { return true }
            let mid = dirs[Int(a - base)] + dirs[Int(b - base)] + dirs[Int(c - base)]
            return region.keeps(simd_length(mid) > 1e-6 ? simd_normalize(mid) : mid)
        }
        func area(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> Bool {
            let pa = m.positions[Int(a)], pb = m.positions[Int(b)], pc = m.positions[Int(c)]
            // Slivers at a pole (a column's edge a hair's breadth from it) are left out.
            return simd_length(simd_cross(pb - pa, pc - pa)) > 1e-5
        }
        for j in 0..<UInt32(slices) {
            for i in 0..<UInt32(stacks) {
                // a: (column j, row i); b: the next row down; c: the next column; d: both.
                let a = base + j * col + i, b = a + 1, c = a + col, d = c + 1
                if keep(a, c, b), area(a, c, b) { m.indices += [a, c, b] }
                if keep(c, d, b), area(c, d, b) { m.indices += [c, d, b] }
            }
        }
    }

    /// The polar angles (from +Y) between which `region` keeps the direction at azimuth `phi` (radians from +X
    /// toward +Z): its top and bottom edges there, found by bisection. A column it keeps none of is pinched to a
    /// band's top edge (or the pole).
    static func regionSpan(_ region: Region, phi: Float) -> (top: Float, bottom: Float) {
        func direction(_ theta: Float) -> SIMD3<Float> {
            SIMD3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
        }
        let steps = 48
        var first: Int?, last: Int?
        for k in 0...steps where region.keeps(direction(Float.pi * Float(k) / Float(steps))) {
            if first == nil { first = k }
            last = k
        }
        guard let first, let last else {
            // None of this column (a band's front, under a cap's brim): pinch it to the band's top edge, so the
            // neighbouring columns taper to nothing along that edge rather than to the pole.
            if case .band(_, _, _, let top) = region { let t = acos(min(max(top, -1), 1)); return (t, t) }
            return (0, 0)
        }
        func edge(_ inside: Float, _ outside: Float) -> Float {
            var a = inside, b = outside
            for _ in 0..<12 {
                let mid = (a + b) / 2
                if region.keeps(direction(mid)) { a = mid } else { b = mid }
            }
            return a
        }
        let step = Float.pi / Float(steps)
        let top = first == 0 ? 0 : edge(Float(first) * step, Float(first - 1) * step)
        let bottom = last == steps ? .pi : edge(Float(last) * step, Float(last + 1) * step)
        return (top, bottom)
    }

    /// A ring about +Y through `half.x` (along +X) and `half.z` (along +Z), its tube `tube` thick, `arc` radians of
    /// it centred on +X, cut in `segments` round the ring and six round the tube.
    private static func ring(half: SIMD3<Float>, tube: Float, arc: Float, segments: Int, uv: SIMD2<Float>,
                             place: (SIMD3<Float>) -> SIMD3<Float>, turn: Quat, into m: inout Mesh) {
        let around = 6
        let sweep = min(max(arc, 0.1), 2 * .pi)
        let base = UInt32(m.positions.count)
        for i in 0...segments {
            let u = -sweep / 2 + sweep * Float(i) / Float(segments)
            let out = simd_normalize(SIMD3<Float>(cos(u) / max(half.x, 1e-4), 0, sin(u) / max(half.z, 1e-4)))
            let centre = SIMD3<Float>(cos(u) * half.x, 0, sin(u) * half.z)
            for k in 0...around {
                let v = 2 * Float.pi * Float(k) / Float(around)
                let n = out * cos(v) + SIMD3<Float>(0, 1, 0) * sin(v)
                m.vertex(place(centre + n * tube), turn.act(n), uv)
            }
        }
        let row = UInt32(around + 1)
        for i in 0..<UInt32(segments) {
            for k in 0..<UInt32(around) {
                let a = base + i * row + k, b = a + row, c = a + 1, d = b + 1
                m.indices += [a, c, b, c, d, b]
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
