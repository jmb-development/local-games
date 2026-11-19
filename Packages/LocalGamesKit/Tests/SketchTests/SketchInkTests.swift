import XCTest
import GameCore
@testable import Sketch

final class SketchInkTests: XCTestCase {
    func testQuantiseClampsAndRoundTrips() {
        XCTAssertEqual(SketchCanvas.quantise(x: 0, y: 1), SketchPoint(x: 0, y: 4095))
        XCTAssertEqual(SketchCanvas.quantise(x: -3, y: 9), SketchPoint(x: 0, y: 4095))
        XCTAssertEqual(SketchCanvas.quantise(x: .nan, y: .infinity), SketchPoint(x: 0, y: 0))
        let p = SketchCanvas.quantise(x: 0.25, y: 0.5)
        let u = SketchCanvas.unit(p)
        XCTAssertEqual(u.x, 0.25, accuracy: 0.001)
        XCTAssertEqual(u.y, 0.5, accuracy: 0.001)
    }

    func testPackedPointsCodableRoundTripIncludingNegatives() throws {
        let pts = [SketchPoint(x: 0, y: 4095), SketchPoint(x: 1234, y: 17), SketchPoint(x: -5, y: Int16.max)]
        let packed = PackedPoints(pts)
        let data = try GameCoding.encode(packed)
        let back = try GameCoding.decode(PackedPoints.self, from: data)
        XCTAssertEqual(back.points, pts)
        XCTAssertFalse(back.isOnCanvas)
        // 4 bytes per point, base64 plus quotes.
        XCTAssertEqual(data.count, 2 + 16)
        XCTAssertThrowsError(try GameCoding.decode(PackedPoints.self, from: Data("\"AAA\"".utf8)), "not whole points")
        XCTAssertThrowsError(try GameCoding.decode(PackedPoints.self, from: Data("\"not base64!\"".utf8)))
    }

    func testSimplifierKeepsEndsAndCorners() {
        // A straight line collapses to its ends.
        let line = (0...100).map { SketchPoint(x: Int16($0 * 10), y: 500) }
        XCTAssertEqual(StrokeSimplifier.simplify(line, tolerance: 6), [line.first!, line.last!])
        // An L keeps its corner.
        let across: [SketchPoint] = (0...50).map { SketchPoint(x: Int16($0 * 20), y: 0) }
        let down: [SketchPoint] = (1...50).map { SketchPoint(x: 1000, y: Int16($0 * 20)) }
        let ell = across + down
        let s = StrokeSimplifier.simplify(ell, tolerance: 6)
        XCTAssertEqual(s, [SketchPoint(x: 0, y: 0), SketchPoint(x: 1000, y: 0), SketchPoint(x: 1000, y: 1000)])
        // Tiny inputs pass through.
        XCTAssertEqual(StrokeSimplifier.simplify([SketchPoint(x: 1, y: 1)], tolerance: 6).count, 1)
        // Very long input does not recurse.
        let zig = (0..<1_500).map { SketchPoint(x: Int16($0 % 4000), y: Int16(($0 % 2) * 40)) }
        XCTAssertGreaterThan(StrokeSimplifier.simplify(zig, tolerance: 6).count, 2)
    }

    func testPageAppliesChunksAndFinishesStrokes() {
        var page = SketchPage()
        let a = StrokeChunk(strokeID: 0, ink: .red, brush: .thick, points: (0..<10).map { SketchPoint(x: Int16($0 * 30), y: 100) }, ends: false)
        XCTAssertNil(page.rejection(for: a))
        page.apply(a)
        XCTAssertEqual(page.liveStrokeID, 0)
        let b = StrokeChunk(strokeID: 0, ink: .red, brush: .thick, points: [], ends: true)
        XCTAssertNil(page.rejection(for: b))
        page.apply(b)
        XCTAssertNil(page.liveStrokeID)
        XCTAssertEqual(page.strokes.count, 1)
        XCTAssertEqual(page.strokes[0].points.count, 2, "a straight line is simplified to its ends")
        XCTAssertEqual(page.strokes[0].ink, .red)
        // Stale ids and empty new strokes are refused.
        XCTAssertNotNil(page.rejection(for: a))
        XCTAssertNotNil(page.rejection(for: StrokeChunk(strokeID: 5, ink: .red, brush: .thin, points: [], ends: true)))
        XCTAssertNotNil(page.rejection(for: StrokeChunk(strokeID: 5, ink: .red, brush: .thin,
                                                        points: Array(repeating: SketchPoint(x: 1, y: 1), count: SketchLimits.pointsPerChunk + 1), ends: false)))
        XCTAssertNotNil(page.rejection(for: StrokeChunk(strokeID: 5, ink: .red, brush: .thin, points: [SketchPoint(x: 4096, y: 0)], ends: false)))
        // A new id finishes a live stroke implicitly.
        page.apply(StrokeChunk(strokeID: 3, ink: .blue, brush: .thin, points: [SketchPoint(x: 1, y: 1)], ends: false))
        page.apply(StrokeChunk(strokeID: 4, ink: .blue, brush: .thin, points: [SketchPoint(x: 2, y: 2)], ends: false))
        XCTAssertEqual(page.strokes.map(\.id), [0, 3, 4])
        XCTAssertEqual(page.liveStrokeID, 4)
        XCTAssertTrue(page.undo(4))
        XCTAssertNil(page.liveStrokeID)
        XCTAssertFalse(page.undo(4))
        page.clear()
        XCTAssertTrue(page.strokes.isEmpty)
        XCTAssertEqual(page.lastStrokeID, 4, "ids stay monotonic after a clear")
    }

    func testOneVeryLongStrokeIsSimplifiedAsItGrows() {
        var page = SketchPage()
        // A smooth arc, 40 chunks of 50 points: simplification keeps it to a handful of points per chunk.
        var n = 0
        for c in 0..<40 {
            var pts: [SketchPoint] = []
            for _ in 0..<50 {
                let a = Double(n) / 2000 * Double.pi
                pts.append(SketchCanvas.quantise(x: 0.5 + 0.4 * cos(a), y: 0.5 + 0.4 * sin(a)))
                n += 1
            }
            page.apply(StrokeChunk(strokeID: 1, ink: .blue, brush: .thin, points: pts, ends: c == 39))
            XCTAssertLessThan(page.pointCount, 400)
        }
        XCTAssertEqual(page.strokes.count, 1)
        XCTAssertLessThan(page.pointCount, 200)
        XCTAssertEqual(page.strokes[0].points.points.first, SketchCanvas.quantise(x: 0.9, y: 0.5))
    }

    /// A long scribble (random walk, many strokes) never pushes the page past its limits, and the public view
    /// stays far below one 32 KB SharePlay message.
    func testLongScribbleStaysBounded() throws {
        var rng = GameRNG(seed: 99)
        var page = SketchPage()
        var x = 2000, y = 2000
        var stroke = 0
        for _ in 0..<600 {
            for c in 0..<20 {
                var pts: [SketchPoint] = []
                for _ in 0..<12 {
                    x = min(max(x + rng.int(in: -90...90), 0), 4095)
                    y = min(max(y + rng.int(in: -90...90), 0), 4095)
                    pts.append(SketchPoint(x: Int16(x), y: Int16(y)))
                }
                let chunk = StrokeChunk(strokeID: stroke, ink: .black, brush: .medium, points: pts, ends: c == 19)
                if page.rejection(for: chunk) == nil { page.apply(chunk) }
                XCTAssertLessThanOrEqual(page.pointCount, SketchLimits.pointsPerDrawing)
            }
            stroke += 1
        }
        XCTAssertLessThanOrEqual(page.strokes.count, SketchLimits.strokesPerDrawing)
        XCTAssertLessThan(page.inkLeft, 20)
        XCTAssertGreaterThan(page.tolerance, SketchLimits.baseTolerance, "a full page was compacted")
        let size = try GameCoding.encode(page.strokes).count
        XCTAssertLessThan(size, 14_000, "strokes encode to \(size) bytes")
    }
}
