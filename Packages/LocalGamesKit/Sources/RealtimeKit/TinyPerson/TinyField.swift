import Foundation
#if canImport(simd)
import simd
#endif

/// Shapes as distance fields: a function that says how far a point is outside a shape (negative inside). The tiny
/// people (`TinyPerson`) are described this way because two shapes can be blended into one soft one (`join`), so a
/// sleeve grows out of a shoulder instead of being stuck on, and because a surface found from a field has an exact
/// normal however few triangles are laid on it. Only used while a figure is built, never per frame.
enum TinyField {
    typealias P = SIMD3<Float>
    typealias Field = (P) -> Float

    /// The nearer of two shapes, blended over `k`.
    static func join(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }

    /// What both shapes cover, its edge rounded over `k`.
    static func meet(_ a: Float, _ b: Float, _ k: Float) -> Float { -join(-a, -b, k) }

    static func ellipsoid(_ p: P, _ c: P, _ r: P) -> Float {
        let q = p - c
        let k0 = simd_length(q / r), k1 = simd_length(q / (r * r))
        return k1 < 1e-6 ? -min(r.x, min(r.y, r.z)) : k0 * (k0 - 1) / k1
    }

    /// A rounded cone: a ball of radius `r1` at `a` growing into one of `r2` at `b`.
    static func cone(_ p: P, _ a: P, _ b: P, _ r1: Float, _ r2: Float) -> Float {
        let ba = b - a, l2 = simd_dot(ba, ba)
        if l2 < 1e-8 { return simd_length(p - a) - max(r1, r2) }
        let rr = r1 - r2, a2 = l2 - rr * rr, il2 = 1 / l2
        let pa = p - a, y = simd_dot(pa, ba), z = y - l2
        let xv = pa * l2 - ba * y
        let x2 = simd_dot(xv, xv), y2 = y * y * l2, z2 = z * z * l2
        let k = (rr < 0 ? -1 : rr > 0 ? 1 : 0) * rr * rr * x2
        if (z < 0 ? -1 : 1) * a2 * z2 > k { return (x2 + z2).squareRoot() * il2 - r2 }
        if (y < 0 ? -1 : 1) * a2 * y2 < k { return (x2 + y2).squareRoot() * il2 - r1 }
        return ((x2 * max(a2, 0) * il2).squareRoot() + y * rr) * il2 - r1
    }

    static func box(_ p: P, _ c: P, _ half: P, corner: Float) -> Float {
        let q = p - c, d = P(abs(q.x), abs(q.y), abs(q.z)) - (half - P(repeating: corner))
        return simd_length(P(max(d.x, 0), max(d.y, 0), max(d.z, 0))) + min(max(d.x, max(d.y, d.z)), 0) - corner
    }

    /// The way out of the shape at `p` (its surface's normal there).
    static func normal(_ f: Field, _ p: P, step e: Float = 0.012) -> P {
        let g = P(f(p + P(e, 0, 0)) - f(p - P(e, 0, 0)), f(p + P(0, e, 0)) - f(p - P(0, e, 0)),
                  f(p + P(0, 0, e)) - f(p - P(0, 0, e)))
        let l = simd_length(g)
        return l > 1e-7 ? g / l : P(0, 1, 0)
    }

    /// How far it is from `c`, inside the shape, out along `d` to its surface, at most `most` (0 when `c` is outside).
    static func reach(_ f: Field, from c: P, along d: P, most: Float) -> Float {
        var t: Float = 0, low: Float = 0, high = most
        for k in 0..<48 {
            let v = f(c + d * t)
            if k == 0, v >= 0 { return 0 }
            if abs(v) < 0.0008 { break }
            // A stretched shape's field can step past its surface: then back, never beyond where it was still inside.
            if v < 0 { low = t } else { high = t }
            if low >= most { return most }
            t = min(t - v + (v < 0 ? 0.0005 : 0), most)
            if t <= low || t > high || (t == high && high < most) { t = (low + high) / 2 }
        }
        return t
    }

    /// 0 below `a`, 1 above `b`, eased between.
    static func ease(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func radians(_ d: Float) -> Float { d * .pi / 180 }
}
