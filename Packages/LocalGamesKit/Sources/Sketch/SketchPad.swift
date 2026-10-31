import Foundation
import GameCore

/// The drawer's side of the page: strokes drawn on this phone show at once, while their chunks stream to the
/// host. Merges the host's page (public view) with local strokes the host hasn't confirmed yet, and with undos and
/// clears still on their way. Pure logic (no SwiftUI), so it is tested on Linux.
public struct SketchPad: Sendable {
    /// Chunks go out at most this often while the finger moves.
    public static let sendInterval: TimeInterval = 0.12
    /// Points closer than this (canvas units) to the previous one are skipped.
    static let minStep = 3

    public var ink: SketchInk = .black
    public var brush: SketchBrush = .medium
    public var erasing = false

    /// Strokes drawn here (raw points), by id, until the host has finished them.
    public private(set) var local: [Int: SketchStroke] = [:]
    /// Strokes undone here that may still be on the host's page.
    public private(set) var hidden: Set<Int> = []
    /// Strokes below this id were cleared here.
    public private(set) var clearedBelow = 0
    public private(set) var nextID = 0
    /// The stroke under the finger.
    public private(set) var current: Int?
    private var unsent: [SketchPoint] = []
    private var lastSend: Date = .distantPast

    public init() {}

    /// Forget everything (a new round started).
    public mutating func reset() {
        local = [:]
        hidden = []
        clearedBelow = 0
        current = nil
        unsent = []
    }

    // MARK: Drawing

    /// Starts a stroke at `point` and returns the chunk to send now.
    public mutating func begin(at point: SketchPoint, view: Sketch.PublicView, now: Date) -> StrokeChunk {
        let id = max(nextID, view.lastStrokeID + 1)
        nextID = id + 1
        current = id
        let usedInk: SketchInk = erasing ? .eraser : ink
        local[id] = SketchStroke(id: id, ink: usedInk, brush: brush, points: PackedPoints([point]))
        unsent = []
        lastSend = now
        return StrokeChunk(strokeID: id, ink: usedInk, brush: brush, points: [point], ends: false)
    }

    /// Adds a point under the moving finger. Returns chunks to send when it is time to (every `sendInterval`).
    public mutating func move(to point: SketchPoint, now: Date) -> [StrokeChunk] {
        guard let id = current, var stroke = local[id] else { return [] }
        if let last = stroke.points.points.last,
           abs(Int(last.x) - Int(point.x)) < Self.minStep, abs(Int(last.y) - Int(point.y)) < Self.minStep {
            return []
        }
        stroke.points.append(contentsOf: [point])
        local[id] = stroke
        unsent.append(point)
        guard now.timeIntervalSince(lastSend) >= Self.sendInterval || unsent.count >= SketchLimits.pointsPerChunk else { return [] }
        return flush(ends: false, now: now)
    }

    /// The finger lifted: the last chunk(s).
    public mutating func end(now: Date) -> [StrokeChunk] {
        guard current != nil else { return [] }
        let chunks = flush(ends: true, now: now)
        current = nil
        return chunks
    }

    private mutating func flush(ends: Bool, now: Date) -> [StrokeChunk] {
        guard let id = current, let stroke = local[id] else { return [] }
        var chunks: [StrokeChunk] = []
        var rest = unsent[...]
        repeat {
            let part = Array(rest.prefix(SketchLimits.pointsPerChunk))
            rest = rest.dropFirst(part.count)
            chunks.append(StrokeChunk(strokeID: id, ink: stroke.ink, brush: stroke.brush, points: part,
                                      ends: ends && rest.isEmpty))
        } while !rest.isEmpty
        unsent = []
        lastSend = now
        return chunks
    }

    // MARK: Undo / clear

    /// The stroke to remove for an undo (the top one shown), marked hidden here. Nil when the page is blank.
    public mutating func undo(view: Sketch.PublicView) -> Int? {
        guard current == nil, let top = strokes(view).last else { return nil }
        hidden.insert(top.id)
        local[top.id] = nil
        return top.id
    }

    /// Clears the page here. Returns false when nothing was on it.
    public mutating func clear(view: Sketch.PublicView) -> Bool {
        guard current == nil, !strokes(view).isEmpty else { return false }
        clearedBelow = nextID
        local = [:]
        hidden = []
        return true
    }

    // MARK: Merging with the host

    /// What the canvas shows: the host's strokes, with this phone's newer copies on top, minus pending undos.
    public func strokes(_ view: Sketch.PublicView) -> [SketchStroke] {
        var out = view.strokes.filter { $0.id >= clearedBelow && !hidden.contains($0.id) && local[$0.id] == nil }
        out += local.values.filter { $0.id >= clearedBelow && !hidden.contains($0.id) }
        out.sort { $0.id < $1.id }
        return out
    }

    /// Drops local copies the host has finished (or dropped) and undos it has applied.
    public mutating func reconcile(with view: Sketch.PublicView) {
        let onHost = Set(view.strokes.map(\.id))
        for id in Array(local.keys) where id != current {
            let finishedOnHost = onHost.contains(id) && view.liveStrokeID != id
            let droppedByHost = id <= view.lastStrokeID && !onHost.contains(id)
            if finishedOnHost || droppedByHost { local[id] = nil }
        }
        // An undone stroke stays hidden while the host still shows it, or hasn't even seen it yet.
        hidden = hidden.filter { onHost.contains($0) || $0 > view.lastStrokeID }
        // The clear has landed once the host has seen every stroke drawn before it and shows none of them.
        if clearedBelow > 0, view.lastStrokeID >= clearedBelow - 1, view.strokes.allSatisfy({ $0.id >= clearedBelow }) {
            clearedBelow = 0
        }
        nextID = max(nextID, view.lastStrokeID + 1)
    }

    /// The host refused something: forget local strokes it never took, so nothing lingers.
    public mutating func dropUnconfirmed(view: Sketch.PublicView) {
        let onHost = Set(view.strokes.map(\.id))
        for id in Array(local.keys) where id != current && !onHost.contains(id) { local[id] = nil }
    }
}
