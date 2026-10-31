import XCTest
import GameCore
@testable import Sketch

/// The drawer's local pad: optimistic strokes, batching, undo and clear against a host that lags behind.
final class SketchPadTests: XCTestCase {
    private func p(_ x: Int, _ y: Int) -> SketchPoint { SketchPoint(x: Int16(x), y: Int16(y)) }

    private func drawingSim() throws -> (GameSimulator<Sketch>, PlayerID) {
        var sim = GameSimulator<Sketch>(playerCount: 3, seed: 4)
        let d = sim.publicView().drawer!
        try sim.send(.choose(0), as: d)
        return (sim, d)
    }

    func testBatchesPointsAndEndsStrokes() throws {
        var (sim, d) = try drawingSim()
        var pad = SketchPad()
        let t0 = Date(timeIntervalSince1970: 1000)
        let first = pad.begin(at: p(10, 10), view: sim.publicView(), now: t0)
        XCTAssertEqual(first.strokeID, 0)
        try sim.send(.ink(first), as: d)
        // Points within the interval are held back; tiny moves are skipped.
        XCTAssertTrue(pad.move(to: p(11, 11), now: t0.addingTimeInterval(0.01)).isEmpty)
        XCTAssertTrue(pad.move(to: p(40, 40), now: t0.addingTimeInterval(0.02)).isEmpty)
        let batch = pad.move(to: p(80, 80), now: t0.addingTimeInterval(SketchPad.sendInterval + 0.01))
        XCTAssertEqual(batch.count, 1)
        XCTAssertEqual(batch[0].points.points, [p(40, 40), p(80, 80)])
        for c in batch { try sim.send(.ink(c), as: d) }
        XCTAssertEqual(pad.strokes(sim.publicView()).count, 1)
        _ = pad.move(to: p(200, 90), now: t0.addingTimeInterval(SketchPad.sendInterval + 0.03))
        let last = pad.end(now: t0.addingTimeInterval(SketchPad.sendInterval + 0.04))
        XCTAssertEqual(last.last?.ends, true)
        XCTAssertNil(pad.current)
        for c in last { try sim.send(.ink(c), as: d) }
        pad.reconcile(with: sim.publicView())
        XCTAssertTrue(pad.local.isEmpty, "the host finished the stroke, so the local copy goes")
        XCTAssertEqual(pad.strokes(sim.publicView()).map(\.id), [0])
    }

    func testLongMovesSplitIntoChunksTheHostAccepts() throws {
        var (sim, d) = try drawingSim()
        var pad = SketchPad()
        let t0 = Date(timeIntervalSince1970: 0)
        try sim.send(.ink(pad.begin(at: p(0, 0), view: sim.publicView(), now: t0)), as: d)
        var sent: [StrokeChunk] = []
        for i in 1...300 { sent += pad.move(to: p(i * 10, (i * 7) % 4000), now: t0) }   // no time passes
        sent += pad.end(now: t0)
        XCTAssertTrue(sent.allSatisfy { $0.points.count <= SketchLimits.pointsPerChunk })
        for c in sent { try sim.send(.ink(c), as: d) }
        XCTAssertNil(sim.publicView().liveStrokeID)
    }

    func testUndoAndClearHideStrokesUntilTheHostCatchesUp() throws {
        var (sim, d) = try drawingSim()
        var pad = SketchPad()
        let t = Date()
        var queue: [Sketch.Action] = []
        for k in 0..<3 {
            queue.append(.ink(pad.begin(at: p(k * 100, 0), view: sim.publicView(), now: t)))
            queue += pad.end(now: t).map { .ink($0) }
        }
        // Nothing has reached the host yet, but the drawer sees three strokes.
        XCTAssertEqual(pad.strokes(sim.publicView()).map(\.id), [0, 1, 2])
        let undone = try XCTUnwrap(pad.undo(view: sim.publicView()))
        XCTAssertEqual(undone, 2)
        queue.append(.undo(strokeID: undone))
        XCTAssertEqual(pad.strokes(sim.publicView()).map(\.id), [0, 1])
        // The host catches up one action at a time; the drawer's picture never flickers.
        for action in queue {
            try sim.send(action, as: d)
            pad.reconcile(with: sim.publicView())
            XCTAssertEqual(pad.strokes(sim.publicView()).map(\.id), [0, 1])
        }
        XCTAssertTrue(pad.clear(view: sim.publicView()))
        XCTAssertTrue(pad.strokes(sim.publicView()).isEmpty)
        try sim.send(.clear, as: d)
        pad.reconcile(with: sim.publicView())
        XCTAssertEqual(pad.clearedBelow, 0)
        XCTAssertFalse(pad.clear(view: sim.publicView()), "nothing left to clear")
        XCTAssertNil(pad.undo(view: sim.publicView()))
        // New strokes keep counting up.
        let next = pad.begin(at: p(5, 5), view: sim.publicView(), now: t)
        XCTAssertEqual(next.strokeID, 3)
    }

    func testEraserAndNewDrawerStartAfterTheHostsLastID() throws {
        var (sim, d) = try drawingSim()
        try sim.send(.ink(StrokeChunk(strokeID: 41, ink: .red, brush: .thin, points: [p(1, 1)], ends: true)), as: d)
        var pad = SketchPad()
        pad.erasing = true
        pad.brush = .thick
        let c = pad.begin(at: p(9, 9), view: sim.publicView(), now: Date())
        XCTAssertEqual(c.strokeID, 42)
        XCTAssertEqual(c.ink, .eraser)
        XCTAssertEqual(c.brush, .thick)
        pad.reset()
        XCTAssertTrue(pad.local.isEmpty)
        XCTAssertNil(pad.current)
    }

    func testRefusedStrokesAreDropped() throws {
        let (sim, _) = try drawingSim()
        var pad = SketchPad()
        _ = pad.begin(at: p(1, 1), view: sim.publicView(), now: Date())
        _ = pad.end(now: Date())
        XCTAssertEqual(pad.local.count, 1)
        pad.dropUnconfirmed(view: sim.publicView())
        XCTAssertTrue(pad.local.isEmpty)
    }
}
