import Foundation
import GameCore
#if canImport(simd)
import simd
#endif

/// A tiny person's one texture: a painted face, and a small cell for each of the figure's colours. A cell is not flat: it
/// runs from the colour in deep shade at its foot to the colour in the open at its top, and each vertex sits as high in its
/// cell as it is open to the light (`TinyMesh.shade`), which is how a figure gets its soft shading in one material and one
/// draw. The face square is multiplied by the same shading.
///
/// Painted here pixel by pixel, with no drawing library, so what a preview or a test on Linux sees is what the phone shows.
///
///     +--------+----+
///     | cells  |    |
///     +--------+    |
///     |        |ce- |
///     |  face  |lls |
///     |        |    |
///     +--------+----+
public enum TinyPaint {
    public typealias RGB = SIMD3<Float>

    /// A finished texture: four bytes a pixel (red, green, blue, opaque), top row first.
    public struct Bitmap: Sendable {
        public let size: Int
        public var rgba: [UInt8]
    }

    /// The figure's colours.
    public struct Colours: Hashable, Sendable {
        public var cells: [RGB]
        public init(_ colour: (TinyPerson.Swatch) -> RGB) { cells = TinyPerson.Swatch.allCases.map(colour) }
        public subscript(_ s: TinyPerson.Swatch) -> RGB { cells[s.rawValue] }
    }

    // MARK: Layout

    /// How far the face square reaches from the head's middle, up and across.
    static let reach: Float = 1.45
    /// The face square's share of the texture's side; it stands in the lower left corner.
    static let faceShare: Float = 0.75
    private static let cellSide: Float = 0.125

    /// A cell's lower left corner: twelve along the top, two deep, then two columns down the right.
    private static func corner(_ s: TinyPerson.Swatch) -> SIMD2<Float> {
        let i = s.rawValue
        if i < 12 { return [Float(i % 6) * cellSide, faceShare + Float(i / 6) * cellSide] }
        return [faceShare + Float((i - 12) % 2) * cellSide, Float((i - 12) / 2) * cellSide]
    }

    /// Where a vertex of colour `s`, `light` open to the light, sits in the texture (v up), clear of the cell's edges.
    static func cell(_ s: TinyPerson.Swatch, light: Float) -> SIMD2<Float> {
        corner(s) + SIMD2(0.5, 0.2 + 0.6 * min(max(light, 0), 1)) * cellSide
    }

    /// Where a point of the face, about the head's middle, sits in the texture: straight back from in front.
    static func face(_ p: SIMD3<Float>) -> SIMD2<Float> {
        let q = SIMD2((p.z + reach) / (2 * reach), (p.y + reach) / (2 * reach))
        return q.clamped(lowerBound: SIMD2(repeating: 0.01), upperBound: SIMD2(repeating: 0.99)) * faceShare
    }

    /// How a colour looks at `light`: in the open as it is, in a corner darker and warmer. Skin much less so, or a face would
    /// be darker all round its edge than the tone its player picked.
    static func shaded(_ c: RGB, _ light: Float, isSkin: Bool = false) -> RGB {
        let t = min(max(light, 0), 1)
        return c * ((isSkin ? RGB(0.76, 0.67, 0.64) : RGB(0.52, 0.45, 0.46)) * (1 - t) + RGB(repeating: 1) * t)
    }

    /// The shading of the face square, worked out on a coarse grid and smoothed between.
    public struct FaceLight: Sendable {
        static let side = 30
        var values: [Float]

        /// `light` at a place across (to the figure's right) and up from the head's middle.
        init(_ light: (Float, Float) -> Float) {
            values = (0..<Self.side * Self.side).map { i in
                let q = SIMD2(Float(i % Self.side), Float(i / Self.side)) / Float(Self.side - 1) * 2 - 1
                return light(q.x * reach, q.y * reach)
            }
        }
        public static let open = FaceLight { _, _ in 1 }

        func at(_ q: SIMD2<Float>) -> Float {
            let n = Self.side, g = simd_clamp((q / reach + 1) / 2 * Float(n - 1), .zero, SIMD2(repeating: Float(n) - 1.001))
            let i = Int(g.x), j = Int(g.y), f = g - SIMD2(Float(i), Float(j))
            let low = values[j * n + i] * (1 - f.x) + values[j * n + i + 1] * f.x
            let high = values[(j + 1) * n + i] * (1 - f.x) + values[(j + 1) * n + i + 1] * f.x
            return low * (1 - f.y) + high * f.y
        }
    }

    // MARK: Painting

    /// The texture for `look` in `colours`, `size` pixels a side (a multiple of 8).
    public static func bitmap(_ look: AvatarLook, _ colours: Colours, light: FaceLight, size: Int) -> Bitmap {
        var out = Bitmap(size: size, rgba: [UInt8](repeating: 255, count: size * size * 4))
        func put(_ x: Int, _ y: Int, _ c: RGB) {   // y up
            let i = ((size - 1 - y) * size + x) * 4, b = simd_clamp(c, .zero, RGB(repeating: 1)) * 255 + 0.5
            out.rgba[i] = UInt8(b.x); out.rgba[i + 1] = UInt8(b.y); out.rgba[i + 2] = UInt8(b.z)
        }
        let cell = Int(Float(size) * cellSide)
        for s in TinyPerson.Swatch.allCases {
            let at = corner(s) * Float(size), x0 = Int(at.x), y0 = Int(at.y)
            for y in 0..<cell {
                let c = shaded(colours[s], ((Float(y) + 0.5) / Float(cell) - 0.2) / 0.6, isSkin: s == .skin)
                for x in 0..<cell { put(x0 + x, y0 + y, c) }
            }
        }
        let side = Int(Float(size) * faceShare)
        var face = Face(side: side, skin: colours[.skin])
        face.paint(look, hair: colours[.hair])
        for y in 0..<side {
            for x in 0..<side { put(x, y, shaded(face.pixels[y * side + x], light.at(face.place(x, y)), isSkin: true)) }
        }
        return out
    }

    /// A small texture of plain numbers, one for each colour cell and the skin's for the face: how rough each is, or how
    /// glossy its coat. The same layout as `bitmap`.
    public static func values(_ value: (TinyPerson.Swatch) -> Float) -> Bitmap {
        let size = 64, cell = Int(Float(size) * cellSide)
        func byte(_ s: TinyPerson.Swatch) -> UInt8 { UInt8(min(max(value(s), 0), 1) * 255 + 0.5) }
        var out = Bitmap(size: size, rgba: [UInt8](repeating: byte(.skin), count: size * size * 4))
        for s in TinyPerson.Swatch.allCases {
            let at = corner(s) * Float(size), v = byte(s)
            for y in Int(at.y)..<(Int(at.y) + cell) {
                for x in Int(at.x)..<(Int(at.x) + cell) {
                    for k in 0..<3 { out.rgba[((size - 1 - y) * size + x) * 4 + k] = v }
                }
            }
        }
        for i in stride(from: 3, to: out.rgba.count, by: 4) { out.rgba[i] = 255 }
        return out
    }

    /// The face square being painted: shapes laid over one another, each given by how far a place is outside it, so every
    /// edge is smooth. Places are across (to the figure's right) and up from the head's middle.
    struct Face {
        typealias V = SIMD2<Float>
        let side: Int
        let skin: RGB
        var pixels: [RGB]
        private let pixel: Float

        init(side: Int, skin: RGB) {
            self.side = side
            self.skin = skin
            pixels = [RGB](repeating: skin, count: side * side)
            pixel = 2 * reach / Float(side)
        }

        func place(_ x: Int, _ y: Int) -> V { (V(Float(x), Float(y)) + 0.5) * pixel - reach }

        /// Lays `colour` over what is within `size` of `at`: solid inside `shape`, `soft` its edge's width.
        mutating func lay(_ colour: RGB, at c: V, within size: V, soft: Float = 0, most: Float = 1, _ shape: (V) -> Float) {
            let edge = max(soft, pixel), low = (c - size - edge + reach) / pixel, high = (c + size + edge + reach) / pixel
            let x0 = max(Int(low.x), 0), x1 = min(Int(high.x) + 1, side - 1), y0 = max(Int(low.y), 0), y1 = min(Int(high.y) + 1, side - 1)
            guard x0 <= x1, y0 <= y1 else { return }
            for y in y0...y1 {
                for x in x0...x1 {
                    let t = min(max(0.5 - shape(place(x, y)) / edge, 0), 1)
                    guard t > 0 else { continue }
                    let a = most * (soft > 0 ? t * t * (3 - 2 * t) : t), i = y * side + x
                    pixels[i] = pixels[i] * (1 - a) + colour * a
                }
            }
        }

        static func oval(_ p: V, _ c: V, _ r: V) -> Float {
            let q = p - c, k = simd_length(q / r)
            return k < 1e-4 ? -min(r.x, r.y) : k * (k - 1) / max(simd_length(q / (r * r)), 1e-5)
        }
        mutating func oval(_ colour: RGB, _ c: V, _ r: V, soft: Float = 0, most: Float = 1, inside: ((V) -> Float)? = nil) {
            lay(colour, at: c, within: r, soft: soft, most: most) { p in max(Self.oval(p, c, r), inside?(p) ?? -1) }
        }
        /// A brush line through `points`, `wide` across at each.
        mutating func line(_ colour: RGB, _ points: [V], _ wide: [Float], soft: Float = 0) {
            var low = points[0], high = points[0]
            for p in points { low = pointwiseMin(low, p); high = pointwiseMax(high, p) }
            let r = wide.max() ?? 0
            lay(colour, at: (low + high) / 2, within: (high - low) / 2 + r, soft: soft) { p in
                var d = Float.greatestFiniteMagnitude
                for i in 0..<(points.count - 1) {
                    let a = points[i], ab = points[i + 1] - a
                    let t = min(max(simd_dot(p - a, ab) / max(simd_dot(ab, ab), 1e-8), 0), 1)
                    d = min(d, simd_length(p - a - ab * t) - (wide[i] + (wide[i + 1] - wide[i]) * t) / 2)
                }
                return d
            }
        }
        /// Part of an oval's outline from `from` to `to` (degrees up from its right).
        mutating func arc(_ colour: RGB, _ c: V, _ r: V, _ from: Float, _ to: Float, _ wide: Float, soft: Float = 0) {
            let points = (0...20).map { i -> V in
                let a = TinyField.radians(from + (to - from) * Float(i) / 20)
                return c + V(cos(a), sin(a)) * r
            }
            line(colour, points, [Float](repeating: wide, count: points.count), soft: soft)
        }
        /// A curve from `a` past `b` to `c`, `middle` wide in its middle and `ends` at both ends.
        mutating func stroke(_ colour: RGB, _ a: V, _ b: V, _ c: V, middle: Float, ends: Float, soft: Float = 0) {
            let t = (0...20).map { Float($0) / 20 }
            line(colour, t.map { t in a * ((1 - t) * (1 - t)) + b * (2 * t * (1 - t)) + c * (t * t) },
                 t.map { t in middle + (ends - middle) * pow(abs(2 * t - 1), 1.6) }, soft: soft)
        }

        // MARK: The face itself

        mutating func paint(_ look: AvatarLook, hair: RGB) {
            let mix = { (a: RGB, b: RGB, t: Float) in a * (1 - t) + b * t }
            let isDark = (skin.x + skin.y + skin.z) / 3 < 0.45
            let ink = RGB(0.13, 0.09, 0.09)
            // The darker the skin, the more its dark features are set off by a lighter edge, or they vanish at a game's size:
            // the whites of the eyes, a paler brow bone, lips.
            let lift = TinyField.ease(0.56, 0.36, (skin.x + skin.y + skin.z) / 3)
            let pale = mix(skin, [1, 0.80, 0.66], 0.42 * lift)
            let layout = TinyPerson.faceLayout(look.head), eye = layout.eye, my = layout.mouth
            let warm = mix(skin, isDark ? [0.72, 0.20, 0.16] : [0.93, 0.33, 0.30], 0.55)
            let sides: [Float] = [-1, 1]

            // Warmth in the cheeks and the nose; more of it with blush.
            for s in sides { oval(warm, [s * (eye.x + 0.24), -0.40], [0.20, 0.13], soft: 0.22, most: look.extra == 3 ? 1 : 0.55) }
            if look.extra == 3 { for s in sides { oval(warm, [s * (eye.x + 0.24), -0.40], [0.23, 0.15], soft: 0.10, most: 0.55) } }
            oval(warm, [0, -0.28], [0.15, 0.11], soft: 0.16, most: 0.35)
            if look.extra == 2 {   // Freckles.
                let spot = mix(skin, isDark ? [0.16, 0.07, 0.04] : [0.55, 0.27, 0.12], 0.60)
                for s in sides {
                    for q in [V(0.20, -0.33), V(0.33, -0.30), V(0.30, -0.43), V(0.46, -0.38), V(0.45, -0.27), V(0.57, -0.33)] {
                        oval(spot, [q.x * s, q.y], [0.024, 0.024])
                    }
                }
            }
            if look.facialHair == 1 {   // Stubble, clear of the mouth.
                oval(mix(skin, hair, 0.50), [0, -0.84], [0.88, 0.56], soft: 0.14, most: 0.55) { p in
                    -Self.oval(p, [0, my + 0.02], [0.27, 0.13])
                }
            }
            for s in sides {
                eyes(look.eyes, s, eye, ink, isDark: isDark, lift: lift, pale: pale)
                if look.brows > 0 {
                    let fair = (hair.x + hair.y + hair.z) / 3 > 0.8
                    let colour = fair ? mix(hair, skin * 0.6, 0.55) : mix(hair, ink, 0.25)
                    let wide: Float = look.brows == 2 ? 0.12 : 0.078, up: Float = look.brows == 3 ? 0.08 : 0
                    let slant: Float = look.eyes == 8 ? 0.06 : 0
                    let inner = V(s * (eye.x - 0.20), eye.y + 0.335 + up - slant), outer = V(s * (eye.x + 0.23), eye.y + 0.32 + up + slant * 0.6)
                    if lift > 0, simd_length(colour - skin) < 0.45 {
                        stroke(pale, inner, [s * eye.x, eye.y + 0.44 + up], outer, middle: wide + 0.10, ends: wide * 0.45 + 0.08, soft: 0.07)
                    }
                    stroke(colour, [s * (eye.x - 0.20), eye.y + 0.335 + up - slant], [s * eye.x, eye.y + 0.44 + up],
                           [s * (eye.x + 0.23), eye.y + 0.32 + up + slant * 0.6], middle: wide, ends: wide * 0.45)
                }
            }
            let lips = mix(skin, [0.93, 0.52, 0.45], 0.62)
            mouth(look.mouth, my, lip: mix([0.42, 0.12, 0.11], [0.12, 0.03, 0.035], lift), lips: lift > 0 ? mix(skin, lips, lift) : nil)
            if look.extra == 8 {   // A plaster across the nose.
                let c = V(0, -0.25), turn = V(cos(0.12), sin(0.12))
                let local = { (p: V) -> V in V(simd_dot(p - c, turn), simd_dot(p - c, V(-turn.y, turn.x))) }
                let strip = { (p: V) -> Float in
                    let q = simd_abs(local(p)) - V(0.20, 0.075) + 0.055
                    return simd_length(pointwiseMax(q, .zero)) + min(max(q.x, q.y), 0) - 0.055
                }
                lay(skin * 0.72, at: c, within: V(repeating: 0.27)) { strip($0) - 0.012 }
                lay([0.93, 0.72, 0.55], at: c, within: V(repeating: 0.26), strip)
                lay([0.98, 0.86, 0.73], at: c, within: V(repeating: 0.1)) { p in
                    let q = simd_abs(local(p)) - V(0.07, 0.062)
                    return max(q.x, q.y)
                }
            }
        }

        private mutating func eyes(_ kind: Int, _ s: Float, _ eye: V, _ ink: RGB, isDark: Bool, lift: Float, pale: RGB) {
            let c = V(s * eye.x, eye.y)
            if kind == 5 { return }   // Shades cover them.
            if kind == 1 || (kind == 4 && s < 0) {   // Smiling shut, or the wink.
                if lift > 0 { arc(pale, c + V(0, -0.09), [0.155, 0.15], 6, 174, 0.092 + 0.10, soft: 0.06) }
                arc(ink, c + V(0, -0.09), [0.155, 0.15], 12, 168, 0.092)
                return
            }
            // The whites of the eye showing round it.
            let white = skin * (1 - 0.86 * lift) + RGB(0.98, 0.94, 0.89) * (0.86 * lift)
            if kind == 7 {   // A plain bean.
                if lift > 0 { oval(white, c, V(0.105, 0.175) + 0.042) }
                oval(ink, c, [0.105, 0.175])
                oval([1, 1, 1], c + V(-0.032, 0.075), [0.035, 0.042])
                return
            }
            var r = V(0.155, 0.215)
            if kind == 3 {   // Wide: whites all round.
                oval(ink, c, [0.232, 0.272])
                oval([1, 0.99, 0.97], c, [0.200, 0.240])
                r = [0.125, 0.160]
            }
            // Half shut, or narrowed: a lid straight across, lower toward the nose when focused.
            let lid: ((V) -> Float)? = kind == 2 ? { $0.y - (eye.y + 0.035) }
                : kind == 8 ? { $0.y - (eye.y + 0.095 + 0.42 * (abs($0.x) - eye.x)) } : nil
            if lift > 0, kind != 3 {
                let wide = r + 0.046
                oval(white, c, wide, inside: lid)
            }
            oval(ink, c, r, inside: lid)
            let iris: RGB = isDark ? [0.31, 0.19, 0.13] : [0.37, 0.24, 0.16]
            let cut = lid.map { f in { (p: V) in max(f(p) + 0.035, Self.oval(p, c, r) + 0.012) } } ?? { Self.oval($0, c, r) + 0.012 }
            oval(iris, c + V(0, -0.40 * r.y), [r.x * 0.74, r.y * 0.50], inside: cut)
            oval(ink, c, [r.x * 0.52, r.y * 0.54], inside: cut)
            let high: Float = kind == 2 ? -0.17 : kind == 8 ? -0.02 : 0.30
            oval([1, 1, 1], c + V(-0.38 * r.x, high * r.y), V(repeating: r.x * 0.36), inside: cut)
            oval([0.93, 0.90, 0.86], c + V(0.32 * r.x, -0.52 * r.y), V(repeating: r.x * 0.16), inside: cut)
            switch kind {
            case 2: stroke(ink, c + V(-0.185, 0.030), c + V(0, 0.075), c + V(0.185, 0.030), middle: 0.062, ends: 0.045)
            case 8: stroke(ink, c + V(s * -0.185, 0.015), c + V(0, 0.115), c + V(s * 0.195, 0.165), middle: 0.062, ends: 0.04)
            case 3: break
            default: arc(ink, c + V(0, -0.01), r + 0.012, 22, 158, 0.045)
            }
            if kind == 6 {   // Lashes.
                for (q, l) in [(Float(0.10), Float(0.10)), (0.15, 0.05)] {
                    stroke(ink, c + V(s * q, 0.13 + (0.15 - q) * 0.7), c + V(s * (q + 0.07), 0.16 + l * 0.6), c + V(s * (q + 0.13), 0.22 + l),
                           middle: 0.042, ends: 0.022)
                }
            }
        }

        private mutating func mouth(_ kind: Int, _ y: Float, lip: RGB, lips: RGB?) {
            let tongue = RGB(0.88, 0.42, 0.40)
            switch kind {
            case 1:   // A grin: the lower half of an oval, teeth across its top.
                let c = V(0, y + 0.04), r = V(0.26, 0.245)
                let open = { (p: V) -> Float in max(Self.oval(p, c, r), p.y - c.y) }
                if let lips { lay(lips, at: c, within: r + 0.09, soft: 0.05) { open($0) - 0.055 } }
                lay(lip, at: c, within: r + 0.02) { open($0) - 0.016 }
                oval(tongue, c + V(0, -0.225), [0.17, 0.115], inside: open)
                lay([1, 0.99, 0.965], at: c, within: r) { max(open($0) + 0.010, c.y - 0.068 - $0.y) }
            case 2:
                if let lips { oval(lips, [0, y], [0.15, 0.17], soft: 0.05) }
                oval(lip, [0, y], [0.095, 0.115])
                oval(tongue * 0.8, [0, y - 0.065], [0.055, 0.035])
            case 3:
                if let lips { stroke(lips, [-0.14, y - 0.02], [0.03, y - 0.10], [0.21, y + 0.06], middle: 0.135, ends: 0.10, soft: 0.05) }
                stroke(lip, [-0.14, y - 0.02], [0.03, y - 0.10], [0.21, y + 0.06], middle: 0.052, ends: 0.045)
            case 4:
                if let lips { stroke(lips, [-0.13, y - 0.02], [0, y - 0.045], [0.13, y - 0.02], middle: 0.140, ends: 0.10, soft: 0.05) }
                stroke(lip, [-0.13, y - 0.02], [0, y - 0.045], [0.13, y - 0.02], middle: 0.052, ends: 0.042)
            case 5:   // A smile with the tongue out.
                let c = V(0.06, y - 0.12)
                lay(tongue * 0.72, at: c, within: [0.12, 0.17]) { p in max(Self.oval(p, c, [0.098, 0.128]), p.y - (y - 0.05)) - 0.014 }
                lay(tongue, at: c, within: [0.12, 0.17]) { p in max(Self.oval(p, c, [0.098, 0.128]), p.y - (y - 0.05)) }
                line(tongue * 0.72, [c + V(0, 0.05), c + V(0, -0.03)], [0.016, 0.012])
                if let lips { arc(lips, [0, y + 0.10], [0.20, 0.17], 205, 335, 0.125, soft: 0.05) }
                arc(lip, [0, y + 0.10], [0.20, 0.17], 205, 335, 0.054)
            default:
                if let lips { arc(lips, [0, y + 0.09], [0.19, 0.16], 205, 335, 0.130, soft: 0.05) }
                arc(lip, [0, y + 0.09], [0.19, 0.16], 205, 335, 0.054)
            }
        }
    }
}
