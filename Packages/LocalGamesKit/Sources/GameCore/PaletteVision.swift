import Foundation

/// Colour-vision maths for player colours: how far apart two colours look to people with each kind of colour
/// blindness, and which free palette colour is easiest to tell apart from those already taken. Pure and
/// deterministic, so the host's lobby can use it (no wire change: only the host assigns colours).
///
/// Simulation: Machado, Oliveira & Fernandes (2009) matrices at full severity, applied in linear sRGB; distance:
/// CIE76 ΔE in CIELAB (D65).
public enum PaletteVision {
    /// A kind of colour-vision deficiency.
    public enum Deficiency: CaseIterable, Sendable {
        /// Red-green (green cone missing), the most common.
        case deuteranopia
        /// Red-green (red cone missing).
        case protanopia
        /// Blue-yellow.
        case tritanopia

        fileprivate var matrix: [[Double]] {
            switch self {
            case .deuteranopia:
                return [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]]
            case .protanopia:
                return [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]]
            case .tritanopia:
                return [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.303900]]
            }
        }
    }

    /// An sRGB colour (components 0...1).
    public typealias RGB = (r: Double, g: Double, b: Double)

    /// CIE76 ΔE between two sRGB colours as seen with `deficiency` (nil = typical colour vision).
    public static func deltaE(_ a: RGB, _ b: RGB, as deficiency: Deficiency? = nil) -> Double {
        let la = lab(simulate(a, deficiency)), lb = lab(simulate(b, deficiency))
        let dl = la.0 - lb.0, da = la.1 - lb.1, db = la.2 - lb.2
        return (dl * dl + da * da + db * db).squareRoot()
    }

    /// The smallest ΔE between `a` and `b` over the three simulated deficiencies: how close they can look.
    public static func worstCaseDeltaE(_ a: RGB, _ b: RGB) -> Double {
        Deficiency.allCases.map { deltaE(a, b, as: $0) }.min() ?? 0
    }

    /// The worst-case ΔE between palette entries `i` and `j`.
    public static func paletteDistance(_ i: Int, _ j: Int) -> Double {
        let n = PlayerPalette.count
        return worstCaseDeltaE(PlayerPalette.colors[((i % n) + n) % n], PlayerPalette.colors[((j % n) + n) % n])
    }

    /// The free palette index easiest to tell apart from every index in `taken` (worst case over the three
    /// deficiencies), or nil when every colour is taken. With nothing taken it is 0 (Red).
    ///
    /// It looks one pick ahead, so an early pick does not strand the colours after it: each candidate scores the
    /// smaller of its own distance to `taken` and the best distance the next pick could still reach. Ties go to the
    /// larger own distance, then the lower index. From Red the first four picks are Red, Purple, Teal, Yellow (all
    /// at least 40 ΔE apart under every simulation).
    public static func mostDistinctFreeIndex(taken: Set<Int>) -> Int? {
        let all = Array(0..<PlayerPalette.count)
        let free = all.filter { !taken.contains($0) }
        guard !free.isEmpty else { return nil }
        guard !taken.isEmpty else { return free[0] }
        func minDistance(_ i: Int, to set: Set<Int>) -> Double {
            set.map { paletteDistance(i, $0) }.min() ?? .infinity
        }
        func score(_ i: Int) -> (Double, Double) {
            let own = minDistance(i, to: taken)
            var next = taken
            next.insert(i)
            let ahead = free.filter { $0 != i }.map { minDistance($0, to: next) }.max() ?? .infinity
            return (min(own, ahead), own)
        }
        var best = free[0]
        var bestScore = score(best)
        for i in free.dropFirst() {
            let s = score(i)
            // Round so float noise never flips a tie.
            let a = (s.0 * 1000).rounded(), b = (bestScore.0 * 1000).rounded()
            if a > b || (a == b && (s.1 * 1000).rounded() > (bestScore.1 * 1000).rounded()) {
                best = i
                bestScore = s
            }
        }
        return best
    }

    // MARK: Maths

    private static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }

    /// Linear-RGB result of simulating `deficiency` on an sRGB colour.
    private static func simulate(_ c: RGB, _ deficiency: Deficiency?) -> (Double, Double, Double) {
        let l = [linear(c.r), linear(c.g), linear(c.b)]
        guard let m = deficiency?.matrix else { return (l[0], l[1], l[2]) }
        func row(_ k: Int) -> Double { m[k][0] * l[0] + m[k][1] * l[1] + m[k][2] * l[2] }
        return (row(0), row(1), row(2))
    }

    /// CIELAB (D65) of a linear-RGB colour (clamped to 0...1).
    private static func lab(_ l: (Double, Double, Double)) -> (Double, Double, Double) {
        let r = min(max(l.0, 0), 1), g = min(max(l.1, 0), 1), b = min(max(l.2, 0), 1)
        let x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116.0 }
        let fx = f(x), fy = f(y), fz = f(z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }
}
