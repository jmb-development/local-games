import XCTest
@testable import AppUI

/// The kitchen's surfaces with depth drawn in (`KitchenSurfaces`): every pattern tiles exactly, keeps its palette
/// colour from across the table (the light and shade average out), has enough light and shade to read as a
/// surface but never a loud pattern, stays in range, and has relief for its normal map.
final class KitchenSurfacesTests: XCTestCase {
    typealias S = KitchenSurfaces

    /// Sampled on a grid across the tile and one tile over in each direction: the same (so no seams show where
    /// the texture repeats on the cloth and the board).
    func testEveryPatternTiles() {
        for pattern in S.Pattern.allCases {
            for i in 0..<17 {
                for j in 0..<17 {
                    let u = (Float(i) + 0.31) / 17, v = (Float(j) + 0.67) / 17
                    let here = S.sample(pattern, u: u, v: v)
                    for (du, dv) in [(Float(1), Float(0)), (0, 1), (-1, 0), (2, -1)] {
                        let there = S.sample(pattern, u: u + du, v: v + dv)
                        XCTAssertEqual(here.shade, there.shade, accuracy: 1e-3, "\(pattern) at \(u), \(v)")
                        XCTAssertEqual(here.mix, there.mix, accuracy: 1e-3, "\(pattern) at \(u), \(v)")
                        XCTAssertEqual(here.height, there.height, accuracy: 1e-3, "\(pattern) at \(u), \(v)")
                    }
                }
            }
            // And across the seam itself: just inside the edge matches just inside the opposite edge's
            // neighbour closely (no jump in the noise).
            for k in 0..<16 {
                let v = (Float(k) + 0.5) / 16
                let a = S.noise(0.999 * 4, v * 4, period: 4, seed: 1), b = S.noise(4.0, v * 4, period: 4, seed: 1)
                XCTAssertEqual(a, b, accuracy: 0.02)
            }
        }
    }

    /// How much a pattern changes stepping across a line at `at` (u, or v with `alongV`), averaged along it, for
    /// shade, mix and height: just before the line against just after. At 0 that is the seam, where the texture's
    /// last column meets its first when it repeats (`sample` wraps, so u = 1 − ε and u = ε are the two sides).
    private func step(_ sample: (Float, Float) -> S.Sample, at: Float, alongV: Bool) -> SIMD3<Float> {
        let e: Float = 1 / 1024
        var total = SIMD3<Float>(repeating: 0)
        let n = 256
        for k in 0..<n {
            let w = (Float(k) + 0.5) / Float(n)
            let before = at == 0 ? 1 - e : at - e, after = at + e
            let a = alongV ? sample(w, before) : sample(before, w)
            let b = alongV ? sample(w, after) : sample(after, w)
            total += SIMD3(abs(a.shade - b.shade), abs(a.mix - b.mix), abs(a.height - b.height))
        }
        return total / Float(n)
    }

    /// Whether the seam (u or v at 0) steps no more than the same line through the middle of the tile (0.5, where
    /// every pattern's structure repeats as it does at the edge: the gingham's band edge and a thread's, the
    /// chocolate's groove, the wood's and the cookie's smooth noise), so where the texture repeats on the cloth
    /// and the board it looks like any other line of it.
    private func seamless(_ sample: (Float, Float) -> S.Sample) -> Bool {
        for alongV in [false, true] {
            let seam = step(sample, at: 0, alongV: alongV), inside = step(sample, at: 0.5, alongV: alongV)
            for c in 0..<3 where seam[c] > inside[c] * 1.5 + 0.01 { return false }
        }
        return true
    }

    /// Each pattern is continuous across its own seam, in u and in v: just inside one edge (u = 1 − ε) against just
    /// inside the other (u = ε), it changes no more than across the tile's middle. And the check has teeth: the
    /// same patterns squeezed so they don't repeat on the tile's edge show a seam.
    func testEveryPatternIsContinuousAcrossItsSeam() {
        for pattern in S.Pattern.allCases {
            XCTAssertTrue(seamless { S.sample(pattern, u: $0, v: $1) }, "\(pattern)")
        }
        // The smooth ones (no thread or band edge drawn on the tile's edge) change across it no more than across a
        // typical line of the tile (the wood's fine grain lines and knife marks are steep anywhere).
        for pattern in [S.Pattern.board, .cookie, .chocolate] {
            let sample: (Float, Float) -> S.Sample = { S.sample(pattern, u: $0, v: $1) }
            for alongV in [false, true] {
                let seam = step(sample, at: 0, alongV: alongV)
                var typical = SIMD3<Float>(repeating: 0)
                for k in 1..<16 { typical += step(sample, at: Float(k) / 16, alongV: alongV) / 15 }
                for c in 0..<3 {
                    XCTAssertLessThanOrEqual(seam[c], typical[c] * 2 + 0.002, "\(pattern) along v \(alongV): \(c)")
                }
            }
        }
        // Not a whole number of repeats across the tile: the seam shows.
        for pattern in [S.Pattern.board, .cookie, .chocolate] {
            XCTAssertFalse(seamless { S.sample(pattern, u: $0 * 0.87, v: $1 * 0.87) }, "\(pattern) squeezed")
        }
    }

    /// The light and shade average out (within a few percent), so a material keeps its palette colour from
    /// across the table and on the simple tier's flat stand-in; the gingham's dyed threads average to half the
    /// cloth (half of each single band, all of each crossing, none elsewhere).
    func testTheyKeepTheirColourFromAfar() {
        for pattern in S.Pattern.allCases {
            let mean = S.average(pattern)
            XCTAssertEqual(mean.shade, 1, accuracy: 0.06, "\(pattern)")
        }
        XCTAssertEqual(S.average(.gingham).mix, 0.5, accuracy: 0.05, "gingham: half the threads coloured on average")
        XCTAssertEqual(S.average(.linen).mix, 0, accuracy: 1e-6)
        XCTAssertEqual(S.meanMix(.gingham), S.average(.gingham, grid: 32).mix)
    }

    /// Enough light and shade to read as a surface (no flat colour), but never a loud pattern; every value in
    /// range.
    func testTheyHaveDepthButStayQuiet() {
        for pattern in S.Pattern.allCases {
            var lo: Float = 9, hi: Float = -9, hLo: Float = 9, hHi: Float = -9
            for i in 0..<64 {
                for j in 0..<64 {
                    let s = S.sample(pattern, u: (Float(i) + 0.5) / 64, v: (Float(j) + 0.5) / 64)
                    lo = min(lo, s.shade)
                    hi = max(hi, s.shade)
                    hLo = min(hLo, s.height)
                    hHi = max(hHi, s.height)
                    XCTAssertTrue((0...1).contains(s.mix), "\(pattern) mix \(s.mix)")
                    XCTAssertTrue((0...1).contains(s.height), "\(pattern) height \(s.height)")
                    XCTAssertTrue((-1...1).contains(s.rough), "\(pattern) rough \(s.rough)")
                }
            }
            XCTAssertGreaterThan(hi - lo, 0.12, "\(pattern) has light and shade")
            XCTAssertLessThan(hi - lo, 0.8, "\(pattern) stays quiet")
            XCTAssertGreaterThan(lo, 0.5, "\(pattern) never goes near black")
            XCTAssertLessThan(hi, 1.45, "\(pattern) never blows out")
            XCTAssertGreaterThan(hHi - hLo, 0.2, "\(pattern) has relief for its normal map")
        }
    }

    /// The chocolate's squares stand up out of their groove and are lit from the top left: the top-left bevel
    /// brighter than the bottom-right one.
    func testTheChocolateIsRaisedAndLit() {
        let top = S.sample(.chocolate, u: 0.25, v: 0.5), groove = S.sample(.chocolate, u: 0.5, v: 0.5)
        XCTAssertGreaterThan(top.height, 0.95)
        XCTAssertLessThan(groove.height, 0.05)
        XCTAssertGreaterThan(top.shade, groove.shade)
        XCTAssertLessThan(top.rough, groove.rough, "tempered tops shine; the groove is duller")
        // The bevels: the left one (rising to the right) faces the light, the right one (falling) is away.
        let lit = S.sample(.chocolate, u: 0.055, v: 0.5), shaded = S.sample(.chocolate, u: 0.445, v: 0.5)
        XCTAssertGreaterThan(lit.shade, shaded.shade)
    }

    /// The weave: neighbouring crossings alternate which thread is on top, so the gingham's single bands are
    /// half coloured thread by thread, and the crossing of two bands fully.
    func testTheGinghamIsWoven() {
        let n = Float(S.threads)
        func at(_ i: Int, _ j: Int, band: (Float, Float)) -> Float {
            S.sample(.gingham, u: band.0 + (Float(i) + 0.5) / n, v: band.1 + (Float(j) + 0.5) / n).mix
        }
        // Inside the warp band only (u < 0.5, v > 0.5): one crossing coloured, the next not.
        XCTAssertGreaterThan(abs(at(2, 0, band: (0, 0.5)) - at(3, 0, band: (0, 0.5))), 0.9)
        // Where both bands cross: coloured whichever thread is on top.
        XCTAssertGreaterThan(at(2, 2, band: (0, 0)), 0.95)
        XCTAssertGreaterThan(at(3, 2, band: (0, 0)), 0.95)
        // Outside both: plain.
        XCTAssertLessThan(at(2, 2, band: (0.5, 0.5)), 0.05)
    }
}
