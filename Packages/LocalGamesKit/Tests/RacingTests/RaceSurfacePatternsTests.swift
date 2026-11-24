#if canImport(CoreGraphics)
import XCTest
import CoreGraphics
import AppUI
@testable import Racing

/// The Midnight Snack Cup's road textures (`RaceSurfacePatterns`): each tiles without a seam, averages out to its
/// own colour from across the room, and has enough light and shade to read as a surface rather than a tint.
final class RaceSurfacePatternsTests: XCTestCase {
    private let pixels = 256

    private func rgba(_ look: RaceScene.Surface.Look) throws -> [UInt8] {
        let ctx = try XCTUnwrap(RaceSurfacePatterns.image(look, pixels: pixels))
        let data = try XCTUnwrap(ctx.data)
        let bytes = ctx.bytesPerRow * pixels
        let row = ctx.bytesPerRow
        let raw = data.bindMemory(to: UInt8.self, capacity: bytes)
        var out = [UInt8](repeating: 0, count: pixels * pixels * 4)
        for y in 0..<pixels {
            for x in 0..<(pixels * 4) { out[y * pixels * 4 + x] = raw[y * row + x] }
        }
        return out
    }

    /// The average colour difference between column (or row) `a` and `b`, over the whole tile.
    private func step(_ p: [UInt8], _ a: Int, _ b: Int, columns: Bool) -> Double {
        var total = 0.0
        for k in 0..<pixels {
            let i = columns ? (k * pixels + a) * 4 : (a * pixels + k) * 4
            let j = columns ? (k * pixels + b) * 4 : (b * pixels + k) * 4
            for c in 0..<3 { total += abs(Double(p[i + c]) - Double(p[j + c])) }
        }
        return total / Double(pixels * 3)
    }

    /// Where the texture repeats (its last column against its first, its last row against its first), it changes
    /// no more than between neighbouring columns or rows anywhere inside it: no seam shows on a long straight.
    func testEveryPatternTilesWithoutASeam() throws {
        for look in RaceSurfacePatterns.looks {
            let p = try rgba(look)
            for columns in [true, false] {
                let seam = step(p, pixels - 1, 0, columns: columns)
                var inside = 0.0
                for k in 1..<(pixels - 1) { inside += step(p, k - 1, k, columns: columns) }
                inside /= Double(pixels - 2)
                XCTAssertLessThan(seam, inside * 1.6 + 1, "\(look): a seam \(columns ? "across" : "along")")
            }
        }
    }

    /// And the check has teeth: half a tile's offset of a real texture shows as a seam.
    func testTheSeamCheckFindsASeam() throws {
        let p = try rgba(.milk)
        var shifted = p
        for y in 0..<pixels {
            for x in 0..<pixels {
                let from = (y * pixels + (x + pixels / 2 + 17) % pixels) * 4
                for c in 0..<4 where x >= pixels / 2 { shifted[(y * pixels + x) * 4 + c] = p[from + c] }
            }
        }
        let seam = step(shifted, pixels / 2 - 1, pixels / 2, columns: true)
        var inside = 0.0
        for k in 1..<(pixels / 2 - 1) { inside += step(shifted, k - 1, k, columns: true) }
        inside /= Double(pixels / 2 - 2)
        XCTAssertGreaterThan(seam, inside * 1.6 + 1)
    }

    /// From across the room each reads as its own colour, with light and shade in it (never a flat tint).
    func testEachKeepsItsColourAndHasDepth() throws {
        for look in RaceSurfacePatterns.looks {
            let p = try rgba(look)
            var sum = [0.0, 0.0, 0.0], lum: [Double] = []
            for i in stride(from: 0, to: p.count, by: 4) {
                for c in 0..<3 { sum[c] += Double(p[i + c]) }
                lum.append(0.3 * Double(p[i]) + 0.59 * Double(p[i + 1]) + 0.11 * Double(p[i + 2]))
            }
            let n = Double(pixels * pixels)
            let mean = HexColor(red: sum[0] / n / 255, green: sum[1] / n / 255, blue: sum[2] / n / 255)
            let base = RaceSurfacePatterns.base(look)
            let off = abs(mean.red - base.red) + abs(mean.green - base.green) + abs(mean.blue - base.blue)
            XCTAssertLessThan(off, 0.35, "\(look): averages near its colour")
            let average = lum.reduce(0, +) / n
            let spread = (lum.map { ($0 - average) * ($0 - average) }.reduce(0, +) / n).squareRoot()
            XCTAssertGreaterThan(spread, 4, "\(look): light and shade, not a flat tint")
            XCTAssertLessThan(spread, 60, "\(look): never a loud pattern")
        }
    }
}
#endif
