import Foundation

// Drawing data for Sketch: compact, quantised strokes that stream from the drawer to the host in small chunks and
// ride in the public view. Everything here is pure and tested on Linux.

/// The pen colours. `eraser` paints the paper colour.
public enum SketchInk: Int, Codable, Sendable, Hashable, CaseIterable {
    case black, red, orange, yellow, green, blue, purple, brown, eraser

    /// The colours offered in the palette, in order (the eraser is a separate tool).
    public static let colours: [SketchInk] = [.black, .red, .orange, .yellow, .green, .blue, .purple, .brown]

    /// (red, green, blue) in 0...1: a felt-tip set picked to sit on cream paper (warm ink, not pure black), and
    /// for the eraser the paper itself (`KitchenPalette.cardStock`, #FFFDF8), so a rubbed-out line disappears.
    /// Local look only: strokes carry the ink's raw value, never its colour.
    public var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .black: return (0.169, 0.129, 0.110)   // #2B211C, the app's ink
        case .red: return (0.824, 0.227, 0.173)     // #D23A2C
        case .orange: return (0.933, 0.455, 0.141)  // #EE7424
        case .yellow: return (0.949, 0.722, 0.102)  // #F2B81A
        case .green: return (0.227, 0.604, 0.333)   // #3A9A55
        case .blue: return (0.184, 0.384, 0.769)    // #2F62C4
        case .purple: return (0.494, 0.298, 0.776)  // #7E4CC6
        case .brown: return (0.541, 0.353, 0.212)   // #8A5A36
        case .eraser: return (1.0, 0.992, 0.973)    // #FFFDF8, the paper
        }
    }

    /// Spoken / accessibility name.
    public var name: String {
        switch self {
        case .black: return "Black"
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .brown: return "Brown"
        case .eraser: return "Eraser"
        }
    }
}

/// Brush sizes. Widths are fractions of the (square) canvas side, so a drawing looks the same on every screen.
public enum SketchBrush: Int, Codable, Sendable, Hashable, CaseIterable {
    case thin, medium, thick

    /// Line width as a fraction of the canvas side.
    public var width: Double {
        switch self {
        case .thin: return 0.008
        case .medium: return 0.018
        case .thick: return 0.04
        }
    }

    /// The eraser is a little wider than the pen at the same size, so it is easier to aim.
    public func width(for ink: SketchInk) -> Double { ink == .eraser ? width * 1.8 : width }

    public var name: String {
        switch self {
        case .thin: return "Thin"
        case .medium: return "Medium"
        case .thick: return "Thick"
        }
    }
}

/// A point on the canvas, quantised to `SketchCanvas.resolution` steps per side (0 = left/top).
public struct SketchPoint: Hashable, Sendable {
    public var x: Int16
    public var y: Int16
    public init(x: Int16, y: Int16) { self.x = x; self.y = y }
}

/// Canvas geometry shared by the drawer, the host and every guesser.
public enum SketchCanvas {
    /// Largest coordinate: points are `0...resolution` on both axes of a square canvas.
    public static let resolution: Int16 = 4095

    /// Quantises a point given as fractions of the canvas side (clamped to the canvas).
    public static func quantise(x: Double, y: Double) -> SketchPoint {
        func q(_ v: Double) -> Int16 {
            guard v.isFinite else { return 0 }
            let scaled = (min(max(v, 0), 1) * Double(resolution)).rounded()
            return Int16(scaled)
        }
        return SketchPoint(x: q(x), y: q(y))
    }

    /// The point as fractions of the canvas side.
    public static func unit(_ p: SketchPoint) -> (x: Double, y: Double) {
        (Double(p.x) / Double(resolution), Double(p.y) / Double(resolution))
    }
}

/// A list of points stored as interleaved Int16 pairs and encoded as one base64 string of little-endian bytes
/// (4 bytes per point before base64; URL-safe alphabet, no padding), which keeps the JSON views small.
public struct PackedPoints: Hashable, Sendable, Codable {
    public private(set) var points: [SketchPoint]

    public init(_ points: [SketchPoint] = []) { self.points = points }

    public var count: Int { points.count }
    public var isEmpty: Bool { points.isEmpty }

    public mutating func append(contentsOf other: [SketchPoint]) { points.append(contentsOf: other) }

    /// True when every coordinate is on the canvas.
    public var isOnCanvas: Bool {
        points.allSatisfy { (0...SketchCanvas.resolution).contains($0.x) && (0...SketchCanvas.resolution).contains($0.y) }
    }

    public init(from decoder: Decoder) throws {
        // URL-safe base64 without padding (JSONEncoder would escape every "/" as "\/").
        var text = try decoder.singleValueContainer().decode(String.self)
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        if text.count % 4 != 0 { text += String(repeating: "=", count: 4 - text.count % 4) }
        guard let data = Data(base64Encoded: text), data.count % 4 == 0 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad point data"))
        }
        var pts: [SketchPoint] = []
        pts.reserveCapacity(data.count / 4)
        let bytes = [UInt8](data)
        var i = 0
        while i < bytes.count {
            let x = Int16(bitPattern: UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8)
            let y = Int16(bitPattern: UInt16(bytes[i + 2]) | UInt16(bytes[i + 3]) << 8)
            pts.append(SketchPoint(x: x, y: y))
            i += 4
        }
        points = pts
    }

    public func encode(to encoder: Encoder) throws {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(points.count * 4)
        for p in points {
            let x = UInt16(bitPattern: p.x), y = UInt16(bitPattern: p.y)
            bytes.append(UInt8(x & 0xFF)); bytes.append(UInt8(x >> 8))
            bytes.append(UInt8(y & 0xFF)); bytes.append(UInt8(y >> 8))
        }
        var c = encoder.singleValueContainer()
        let text = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        try c.encode(text)
    }
}

/// One stroke on the page. Short coding keys keep the public view compact.
public struct SketchStroke: Hashable, Sendable, Codable, Identifiable {
    /// Chosen by the drawer's phone; strictly increasing through the match.
    public var id: Int
    public var ink: SketchInk
    public var brush: SketchBrush
    public var points: PackedPoints

    public init(id: Int, ink: SketchInk, brush: SketchBrush, points: PackedPoints) {
        self.id = id
        self.ink = ink
        self.brush = brush
        self.points = points
    }

    private enum CodingKeys: String, CodingKey { case id = "i", ink = "c", brush = "b", points = "p" }
}

/// A slice of a stroke, sent by the drawer every ~120 ms while the finger moves.
public struct StrokeChunk: Hashable, Sendable, Codable {
    public var strokeID: Int
    public var ink: SketchInk
    public var brush: SketchBrush
    public var points: PackedPoints
    /// True on the last chunk of a stroke (finger lifted). It may carry no points.
    public var ends: Bool

    public init(strokeID: Int, ink: SketchInk, brush: SketchBrush, points: [SketchPoint], ends: Bool) {
        self.strokeID = strokeID
        self.ink = ink
        self.brush = brush
        self.points = PackedPoints(points)
        self.ends = ends
    }

    private enum CodingKeys: String, CodingKey { case strokeID = "i", ink = "c", brush = "b", points = "p", ends = "e" }
}

/// Limits that keep every view small enough for SharePlay (well under one 32 KB message).
public enum SketchLimits {
    /// Most points one chunk may carry.
    public static let pointsPerChunk = 96
    /// Most points on one page (all strokes together, after simplification).
    public static let pointsPerDrawing = 1800
    /// Most strokes on one page.
    public static let strokesPerDrawing = 150
    /// Finished strokes stay "recent" (sent in the public view with every chunk) until they hold an eighth of the
    /// settled points (between `recentPointsFloor` and this) or number `recentStrokes`; then they settle into the
    /// private views. Keeps a chunk's update near 1 KB.
    public static let recentPoints = 200
    public static let recentPointsFloor = 24
    public static let recentStrokes = 12
    /// The stroke in progress is simplified whenever it has gained this many raw points since the last time.
    public static let liveSimplifyThreshold = 200
    /// Ramer-Douglas-Peucker tolerance in canvas units (4095 per side): about 0.15 % of the side.
    public static let baseTolerance: Double = 6
    /// The tolerance never grows past this when a full page is compacted.
    public static let maxTolerance: Double = 48
}

/// Ramer-Douglas-Peucker line simplification on quantised points.
public enum StrokeSimplifier {
    /// Keeps the first and last point and every point farther than `tolerance` (canvas units) from the
    /// simplified line. Iterative, so a very long stroke cannot overflow the stack.
    public static func simplify(_ points: [SketchPoint], tolerance: Double) -> [SketchPoint] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack: [(Int, Int)] = [(0, points.count - 1)]
        while let (start, end) = stack.popLast() {
            guard end > start + 1 else { continue }
            var maxDistance = -1.0
            var index = start
            for i in (start + 1)..<end {
                let d = distance(points[i], fromSegment: points[start], points[end])
                if d > maxDistance { maxDistance = d; index = i }
            }
            if maxDistance > tolerance {
                keep[index] = true
                stack.append((start, index))
                stack.append((index, end))
            }
        }
        var out: [SketchPoint] = []
        out.reserveCapacity(points.count / 2)
        for (i, p) in points.enumerated() where keep[i] { out.append(p) }
        return out
    }

    static func distance(_ p: SketchPoint, fromSegment a: SketchPoint, _ b: SketchPoint) -> Double {
        let px = Double(p.x), py = Double(p.y)
        let ax = Double(a.x), ay = Double(a.y), bx = Double(b.x), by = Double(b.y)
        let dx = bx - ax, dy = by - ay
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return ((px - ax) * (px - ax) + (py - ay) * (py - ay)).squareRoot() }
        let t = min(max(((px - ax) * dx + (py - ay) * dy) / lengthSquared, 0), 1)
        let cx = ax + t * dx, cy = ay + t * dy
        return ((px - cx) * (px - cx) + (py - cy) * (py - cy)).squareRoot()
    }
}

/// The page being drawn this round: finished strokes plus the one in progress, kept under `SketchLimits`.
public struct SketchPage: Hashable, Sendable, Codable {
    /// Every stroke in drawing order. The last one is still being drawn when `liveStrokeID` names it.
    public private(set) var strokes: [SketchStroke] = []
    public private(set) var liveStrokeID: Int?
    /// Highest stroke id ever accepted (through the whole match), so stale chunks are recognised.
    public private(set) var lastStrokeID: Int
    /// Strokes with a lower id are settled (see `settledStrokes`).
    public private(set) var settledBelow = 0
    /// The tolerance finished strokes are currently simplified with (grows when the page fills up).
    public private(set) var tolerance: Double = SketchLimits.baseTolerance
    /// Points of the live stroke already simplified; only the tail after them is simplified again, so a long
    /// jagged stroke never costs more than one threshold's worth of work per chunk.
    var liveSimplified = 0

    public init(lastStrokeID: Int = -1) {
        self.lastStrokeID = lastStrokeID
        settledBelow = lastStrokeID + 1
    }

    public var pointCount: Int { strokes.reduce(0) { $0 + $1.points.count } }

    /// Settled strokes: finished, and older than the newest few. They change only every few strokes (or on an
    /// undo, a clear or a compaction), so they travel in the private views, which are only re-sent on change.
    public var settledStrokes: [SketchStroke] { strokes.filter { $0.id < settledBelow } }

    /// The newest strokes, the last of them possibly still being drawn. Small (`SketchLimits.recentPoints`), so
    /// the public view can carry them with every chunk.
    public var recentStrokes: [SketchStroke] { strokes.filter { $0.id >= settledBelow } }

    /// Moves the finished recent strokes to the settled ones once they are worth re-sending the settled part
    /// for: a small page settles almost every stroke (cheap), a big one lets about an eighth of its points pile
    /// up first (at most `SketchLimits.recentPoints` or `SketchLimits.recentStrokes` strokes).
    mutating func settleIfNeeded() {
        let finished = strokes.filter { $0.id >= settledBelow && $0.id != liveStrokeID }
        guard let newest = finished.last else { return }
        let settledPoints = strokes.reduce(0) { $0 + ($1.id < settledBelow ? $1.points.count : 0) }
        let budget = min(max(settledPoints / 8, SketchLimits.recentPointsFloor), SketchLimits.recentPoints)
        guard finished.count >= SketchLimits.recentStrokes
                || finished.reduce(0, { $0 + $1.points.count }) >= budget else { return }
        settledBelow = newest.id + 1
    }

    /// Ink left on the page, 0...100 (percent of `SketchLimits.pointsPerDrawing`).
    public var inkLeft: Int {
        let used = Double(pointCount) / Double(SketchLimits.pointsPerDrawing)
        return max(0, min(100, Int(((1 - used) * 100).rounded(.down))))
    }

    /// Why a chunk can't be applied, or nil when it can.
    public func rejection(for chunk: StrokeChunk) -> String? {
        guard chunk.points.count <= SketchLimits.pointsPerChunk else { return "Too many points at once" }
        guard chunk.points.isOnCanvas else { return "That's off the page" }
        if chunk.strokeID == liveStrokeID { return nil }
        guard chunk.strokeID > lastStrokeID else { return "That line was already finished" }
        guard !chunk.points.isEmpty else { return "A line needs at least one point" }
        guard strokes.count < SketchLimits.strokesPerDrawing || liveStrokeID != nil else {
            return "The page is full. Undo or clear to keep drawing."
        }
        return nil
    }

    /// Applies a chunk that passed `rejection(for:)`. Points beyond the page's capacity are dropped (the UI shows
    /// the ink running out).
    public mutating func apply(_ chunk: StrokeChunk) {
        if chunk.strokeID != liveStrokeID {
            finishLive()
            if strokes.count >= SketchLimits.strokesPerDrawing { return }
            strokes.append(SketchStroke(id: chunk.strokeID, ink: chunk.ink, brush: chunk.brush, points: PackedPoints()))
            liveStrokeID = chunk.strokeID
            lastStrokeID = chunk.strokeID
            liveSimplified = 0
        }
        let last = strokes.count - 1
        var incoming = chunk.points.points
        let room = SketchLimits.pointsPerDrawing - pointCount
        if incoming.count > room {
            compact(toFit: incoming.count)
            let newRoom = SketchLimits.pointsPerDrawing - pointCount
            if incoming.count > newRoom { incoming = Array(incoming.prefix(max(0, newRoom))) }
        }
        strokes[last].points.append(contentsOf: incoming)
        if strokes[last].points.count - liveSimplified > SketchLimits.liveSimplifyThreshold {
            simplifyLiveTail(at: last)
        }
        if chunk.ends { finishLive() }
    }

    /// Simplifies the stroke in progress and marks it finished. A stroke that ended with no points is removed.
    public mutating func finishLive() {
        guard let live = liveStrokeID, let i = strokes.lastIndex(where: { $0.id == live }) else { liveStrokeID = nil; return }
        liveStrokeID = nil
        if strokes[i].points.isEmpty {
            strokes.remove(at: i)
        } else {
            simplifyLiveTail(at: i)
        }
        liveSimplified = 0
        settleIfNeeded()
    }

    /// Simplifies the live stroke from its last simplified point on (that point stays as the joint).
    private mutating func simplifyLiveTail(at index: Int) {
        let all = strokes[index].points.points
        let start = max(0, min(liveSimplified, all.count) - 1)
        let tail = StrokeSimplifier.simplify(Array(all[start...]), tolerance: tolerance)
        let merged = Array(all[..<start]) + tail
        strokes[index].points = PackedPoints(merged)
        liveSimplified = merged.count
    }

    /// Removes the stroke with this id (finishing it first if it is live). Returns false when there is none.
    @discardableResult
    public mutating func undo(_ id: Int) -> Bool {
        guard let i = strokes.firstIndex(where: { $0.id == id }) else { return false }
        if liveStrokeID == id { liveStrokeID = nil; liveSimplified = 0 }
        strokes.remove(at: i)
        return true
    }

    public mutating func clear() {
        strokes = []
        liveStrokeID = nil
        liveSimplified = 0
        tolerance = SketchLimits.baseTolerance
    }

    /// Re-simplifies finished strokes with a growing tolerance until `extra` more points fit (or the tolerance
    /// reaches its cap).
    mutating func compact(toFit extra: Int) {
        while pointCount + extra > SketchLimits.pointsPerDrawing, tolerance < SketchLimits.maxTolerance {
            tolerance = min(tolerance * 2, SketchLimits.maxTolerance)
            for i in strokes.indices {
                strokes[i].points = PackedPoints(StrokeSimplifier.simplify(strokes[i].points.points, tolerance: tolerance))
            }
            if let live = liveStrokeID, let i = strokes.lastIndex(where: { $0.id == live }) {
                liveSimplified = strokes[i].points.count
            }
        }
    }
}
