import Foundation

/// The surfaces of the 3D kitchen with depth drawn in (docs/ART_DIRECTION.md 8c, "Surfaces with depth"): woven
/// cloth whose threads go over and under, a bread board's grain with its pores and knife marks, a chocolate bar's
/// raised squares, a baked cookie's crumb. Each is a pattern over a texture's (u, v), with the light and shade a
/// real surface would have baked into it (so the depth shows on every graphics tier, even with no normal map) and
/// a height field for a normal map where the tier draws one (`KitchenTextures.surface`, iOS). Pure maths, so the
/// patterns are unit-tested on Linux: they tile exactly (`f(u + 1, v) == f(u, v)`), they average to no change of
/// colour (a material keeps its palette colour from across the table), and they have enough light and shade to
/// stop the surface reading flat without becoming a loud pattern.
public enum KitchenSurfaces {
    /// What a pattern gives at a point: `shade` multiplies the colour (about 1 on average), `mix` blends toward the
    /// pattern's second colour (the gingham's check, the wood's darker grain, the chocolate's darker groove, the
    /// cookie's toasted brown; 0 none ... 1 all), `height` is the surface's relief for a normal map (0 ... 1) and
    /// `rough` nudges the roughness (-1 glossier ... 1 rougher).
    public struct Sample: Sendable, Hashable {
        public var shade: Float
        public var mix: Float
        public var height: Float
        public var rough: Float
    }

    public enum Pattern: String, CaseIterable, Sendable, Hashable {
        /// Gingham woven as a cloth is: one check repeat (two bands each way) per tile, `threads` threads across
        /// it, each crossing showing the thread on top (coloured or plain, so a single band is half and half and
        /// the overlap all coloured), rounded threads in light and shade, and a little fibre.
        case gingham
        /// Plain woven cloth (linen, a tea towel): the gingham's weave with no check.
        case linen
        /// A bread board's long grain along u: latewood lines that wander, pores, a few fine knife marks.
        case board
        /// A chocolate bar's face: two raised squares side by side, bevelled, in light from the top left.
        case chocolate
        /// A baked cookie's top: crumb and pits at a few sizes, and a toasted mottle.
        case cookie
    }

    /// The threads across one gingham repeat (and one linen tile).
    public static let threads = 48

    /// `pattern` at (u, v). Tiles on whole numbers of u and v.
    public static func sample(_ pattern: Pattern, u: Float, v: Float) -> Sample {
        let u = fract(u), v = fract(v)
        switch pattern {
        case .gingham: return weave(u: u, v: v, check: true)
        case .linen: return weave(u: u, v: v, check: false)
        case .board: return board(u: u, v: v)
        case .chocolate: return chocolate(u: u, v: v)
        case .cookie: return cookie(u: u, v: v)
        }
    }

    /// The pattern's mean `shade` and `mix` over a `grid` x `grid` sampling of one tile: what the surface looks
    /// like from far away (and its flat colour on the simple tier).
    public static func average(_ pattern: Pattern, grid: Int = 64) -> (shade: Float, mix: Float) {
        var shade: Float = 0, mix: Float = 0
        for y in 0..<grid {
            for x in 0..<grid {
                let s = sample(pattern, u: (Float(x) + 0.5) / Float(grid), v: (Float(y) + 0.5) / Float(grid))
                shade += s.shade
                mix += s.mix
            }
        }
        let n = Float(grid * grid)
        return (shade / n, mix / n)
    }

    /// The pattern's average blend toward its second colour.
    public static func meanMix(_ pattern: Pattern) -> Float { average(pattern, grid: 32).mix }

    // MARK: Cloth

    static func weave(u: Float, v: Float, check: Bool) -> Sample {
        let n = Float(threads)
        let i = Int(u * n), j = Int(v * n)
        let fu = u * n - Float(i), fv = v * n - Float(j)
        // Plain weave: the warp (running along v) is on top where i + j is even.
        let warpOver = (i + j) % 2 == 0
        // The thread on top is rounded across its width and dips at the ends where it goes under.
        let across = warpOver ? fu : fv, along = warpOver ? fv : fu
        let round = sinPi(across) - 2 / Float.pi
        let dip = sinPi(along) - 2 / Float.pi
        let fibre = noise(u * 64, v * 64, period: 64, seed: 3) - 0.5
        let shade = 1 + 0.2 * round + 0.07 * dip + 0.05 * fibre
        // Gingham: a warp thread is coloured in the first half of the tile, a weft thread in the first half the
        // other way, so the bands cross into one check repeat; the thread on top shows its colour.
        var dye: Float = 0
        if check {
            let warpDyed = u < 0.5, weftDyed = v < 0.5
            let top: Float = (warpOver ? warpDyed : weftDyed) ? 1 : 0
            let under: Float = (warpOver ? weftDyed : warpDyed) ? 1 : 0
            // The thread underneath shows a little in the gaps at the thread's edges.
            let gap = 1 - sinPi(across)
            dye = top + (under - top) * 0.35 * gap * gap
        }
        let height = 0.5 + 0.35 * (sinPi(across) * (0.8 + 0.2 * sinPi(along))) - 0.25 * (warpOver ? 0 : 0.2)
        return Sample(shade: shade, mix: dye, height: min(max(height, 0), 1), rough: 0.3 * fibre)
    }

    // MARK: Wood

    static func board(u: Float, v: Float) -> Sample {
        // Growth rings seen along the board: bands across v that wander gently along u (whole periods, so they
        // tile), wider and narrower. Most of the wander is noise that changes across v too, so neighbouring rings
        // drift apart and together as real grain does; a single shared sine wave (the old 0.05 at two cycles)
        // made every ring ripple in step, which read on a phone as rippled sand rather than wood.
        let wander = 0.012 * sin(2 * .pi * u + 1.3)
            + 0.05 * (noise(u * 4, v * 6, period: 4, seed: 11, periodV: 6) - 0.5)
            + 0.015 * (noise(u * 8, v * 12, period: 8, seed: 3, periodV: 12) - 0.5)
        let ring = fract(v * 12 + wander * 12)
        // Latewood: the darker, harder line at the end of each ring.
        let late = smoothstep(0.62, 0.8, ring) * (1 - smoothstep(0.92, 1, ring))
        let fine = fract(v * 31 + wander * 20)
        let streak = 0.35 * smoothstep(0.7, 0.85, fine) * (1 - smoothstep(0.9, 1, fine))
        // Pores: short dark dashes along the grain.
        let pore = smoothstep(0.78, 0.9, noise(u * 16, v * 128, period: 16, seed: 5, periodV: 128))
        // Knife marks: a few fine straight lines across the board (whole periods: they tile).
        var score: Float = 0
        for (a, b, phase) in [(Float(1), Float(3), Float(0.2)), (-2, 1, 0.55), (3, -2, 0.8)] {
            let d = abs(fract(a * u + b * v + phase) - 0.5)
            score = max(score, 1 - smoothstep(0, 0.004, abs(d - 0.25)))
        }
        let mottle = noise(u * 3, v * 6, period: 3, seed: 7, periodV: 6) - 0.5
        let mix = min(1, 0.75 * late + streak + 0.6 * pore)
        let shade = 1 + 0.08 * mottle + 0.1 * score - 0.03 - 0.04 * (late - 0.22)
        let height = 0.6 - 0.25 * late - 0.35 * pore - 0.2 * score
        return Sample(shade: shade, mix: mix, height: min(max(height, 0), 1), rough: 0.5 * late + 0.6 * pore - 0.2)
    }

    // MARK: Chocolate

    /// The chocolate's relief: 1 on the squares' tops, falling over a bevel to 0 in the grooves.
    static func chocolateHeight(u: Float, v: Float) -> Float {
        // Two squares across u, one down v; each square from 0.04 to 0.46 of a half, with a bevel of 0.06.
        let half = fract(u * 2)
        let margin: Float = 0.06, bevel: Float = 0.1
        func edge(_ t: Float) -> Float { smoothstep(margin, margin + bevel, t) * smoothstep(margin, margin + bevel, 1 - t) }
        return edge(half) * edge(v)
    }

    static func chocolate(u: Float, v: Float) -> Sample {
        let h = chocolateHeight(u: u, v: v)
        let e: Float = 1 / 512
        // Light from the top left (u smaller, v smaller is up and left on the face): a bevel rising to the right
        // or downward faces up and left, into the light.
        let du = (chocolateHeight(u: u + e, v: v) - chocolateHeight(u: u - e, v: v)) / (2 * e)
        let dv = (chocolateHeight(u: u, v: v + e) - chocolateHeight(u: u, v: v - e)) / (2 * e)
        let light = (du + dv) * 0.02
        // The groove is in shadow; the top has a soft tempered sheen across it.
        let sheen = 0.04 * sin(2 * .pi * (u * 2 + v)) * h
        let shade = 1 + max(-0.25, min(0.25, light)) + sheen - 0.12 * (1 - h) + 0.05
        return Sample(shade: shade, mix: 0.6 * (1 - h), height: h, rough: -0.6 * h + 0.3 * (1 - h))
    }

    // MARK: Cookie

    static func cookie(u: Float, v: Float) -> Sample {
        let coarse = noise(u * 6, v * 6, period: 6, seed: 21)
        let mid = noise(u * 18, v * 18, period: 18, seed: 22)
        let fine = noise(u * 48, v * 48, period: 48, seed: 23)
        let crumb = 0.5 * coarse + 0.3 * mid + 0.2 * fine
        // Pits: the low spots of the crumb are darker and toasted.
        let pit = 1 - smoothstep(0.25, 0.42, crumb)
        let toast = smoothstep(0.45, 0.85, noise(u * 3, v * 3, period: 3, seed: 24))
        let shade = 1 + 0.22 * (crumb - 0.5) - 0.12 * pit + 0.03
        return Sample(shade: shade, mix: min(1, 0.55 * toast + 0.5 * pit), height: crumb, rough: 0.2 * pit)
    }

    // MARK: Helpers

    /// Value noise in 0 ... 1 that repeats every `period` along x (and `periodV` along y, `period` if nil), smooth
    /// between lattice points.
    public static func noise(_ x: Float, _ y: Float, period: Int, seed: UInt32, periodV: Int? = nil) -> Float {
        let px = max(period, 1), py = max(periodV ?? period, 1)
        let fx = x - x.rounded(.down), fy = y - y.rounded(.down)
        let ix = Int(x.rounded(.down)), iy = Int(y.rounded(.down))
        func lattice(_ a: Int, _ b: Int) -> Float {
            let i = ((a % px) + px) % px, j = ((b % py) + py) % py
            var h = UInt32(truncatingIfNeeded: i) &* 0x27d4_eb2d ^ UInt32(truncatingIfNeeded: j) &* 0x1656_67b1 ^ seed &* 0x9e37_79b9
            h ^= h >> 15
            h = h &* 0x85eb_ca6b
            h ^= h >> 13
            h = h &* 0xc2b2_ae35
            h ^= h >> 16
            return Float(h & 0xFFFF) / 65_535
        }
        let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
        let a = lattice(ix, iy), b = lattice(ix + 1, iy), c = lattice(ix, iy + 1), d = lattice(ix + 1, iy + 1)
        return a + (b - a) * sx + (c - a) * sy + (a - b - c + d) * sx * sy
    }

    static func fract(_ x: Float) -> Float { x - x.rounded(.down) }

    static func sinPi(_ x: Float) -> Float { Float(sin(Double(x) * .pi)) }

    static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = min(max((x - e0) / max(e1 - e0, 1e-6), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
