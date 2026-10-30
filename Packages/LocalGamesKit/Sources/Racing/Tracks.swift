import Foundation
import RealtimeKit

/// A circuit: one of the hand-authored classics or a generated one. Only the `id` ever crosses the wire; every
/// phone rebuilds the `Track` from it (from the table below, or by running `TrackGenerator` on the seed).
public struct RaceTrackInfo: Sendable {
    /// Sent in the public view.
    public let id: RaceTrackID
    /// Friendly name shown in the HUD.
    public let name: String
    /// SF Symbol shown next to the name.
    public let symbol: String
    /// The circuit. The start/finish line is at `centerline.points[0]`; cars drive in point order.
    public let track: Track
    /// Corners, straights and difficulty.
    public let stats: TrackStats

    public init(id: RaceTrackID, name: String, symbol: String, track: Track) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.track = track
        self.stats = TrackStats(track: track)
    }
}

/// Every circuit: three hand-made classics plus any number generated from a seed. Coordinates are world units
/// (roughly points at zoom 1), y-down; the classics are driven clockwise on screen.
public enum RaceTracks {
    /// Half the road width on every circuit (the road is 140 units wide; a car is 26 long).
    public static let halfWidth: Double = 70

    /// Every circuit, indexed by id.
    public static let all: [RaceTrackInfo] = [
        RaceTrackInfo(id: 0, name: "Sunny Oval", symbol: "sun.max.fill",
                      track: Track.oval(center: .zero, radiusX: 900, radiusY: 520, segments: 72, halfWidth: halfWidth)),
        RaceTrackInfo(id: 1, name: "Chicane Park", symbol: "tree.fill",
                      track: Track(catmullRom(chicaneParkControl, samplesPerSegment: 8), halfWidth: halfWidth)),
        RaceTrackInfo(id: 2, name: "Loop Valley", symbol: "mountain.2.fill",
                      track: Track(catmullRom(loopValleyControl, samplesPerSegment: 8), halfWidth: halfWidth)),
    ]

    /// Number of classic circuits.
    public static var count: Int { all.count }

    /// The classic circuit for `id` (wrapping out-of-range ids so a bad id can never crash a client).
    public static func info(_ id: Int) -> RaceTrackInfo {
        let n = all.count
        return all[((id % n) + n) % n]
    }

    /// The `Track` for classic `id`.
    public static func track(_ id: Int) -> Track { info(id).track }

    /// The circuit for any id. A generated one is built on first use (a few milliseconds) and kept in a small
    /// cache, so the host, the bots and every view share one copy.
    public static func info(_ id: RaceTrackID) -> RaceTrackInfo {
        switch id {
        case let .classic(index): return info(index)
        case let .generated(seed): return generatedCache.value(for: id) { generatedInfo(seed: seed) }
        }
    }

    /// The `Track` for any id.
    public static func track(_ id: RaceTrackID) -> Track { info(id).track }

    /// Share of matches raced on a classic circuit (the rest get a freshly generated one).
    public static let classicShare = 4

    /// The circuit for a new match, drawn from the match's random generator: one race in `classicShare` is on a
    /// classic, the rest on a generated circuit.
    public static func pick<R: RandomNumberGenerator>(using rng: inout R) -> RaceTrackID {
        if Int.random(in: 0..<classicShare, using: &rng) == 0 {
            return .classic(Int.random(in: 0..<count, using: &rng))
        }
        return .generated(seed: UInt32.random(in: 0...UInt32.max, using: &rng))
    }

    private static let generatedCache = TrackCache<RaceTrackInfo>(capacity: 8)

    /// Builds (uncached) the circuit for generated `seed`.
    static func generatedInfo(seed: UInt32) -> RaceTrackInfo {
        let track = Track(TrackGenerator.generate(seed: seed).points, halfWidth: halfWidth)
        let stats = TrackStats(track: track)
        let (name, symbol) = TrackNames.name(seed: seed, stats: stats)
        return RaceTrackInfo(id: .generated(seed: seed), name: name, symbol: symbol, track: track)
    }

    // MARK: Authoring

    /// A rounded rectangle with an S-shaped chicane on the bottom straight. Starts mid-way along the top straight.
    static let chicaneParkControl: [Vec2] = [
        Vec2(0, -550), Vec2(650, -550), Vec2(930, -460), Vec2(1020, -200), Vec2(1020, 200), Vec2(930, 460),
        Vec2(650, 550), Vec2(380, 550), Vec2(230, 400), Vec2(30, 400), Vec2(-120, 550), Vec2(-650, 550),
        Vec2(-930, 460), Vec2(-1020, 200), Vec2(-1020, -200), Vec2(-930, -460), Vec2(-650, -550),
    ]

    /// A bean-shaped circuit with a sweeping dent and an esses section. Starts on the top straight.
    static let loopValleyControl: [Vec2] = [
        Vec2(-150, -700), Vec2(450, -720), Vec2(950, -560), Vec2(1150, -150), Vec2(1000, 250), Vec2(620, 300),
        Vec2(330, 420), Vec2(380, 780), Vec2(80, 1050), Vec2(-450, 1000), Vec2(-900, 700), Vec2(-1100, 250),
        Vec2(-1050, -250), Vec2(-750, -600),
    ]

    /// Samples a closed uniform Catmull–Rom spline through `control`, `samplesPerSegment` points per span,
    /// starting exactly at `control[0]`.
    static func catmullRom(_ control: [Vec2], samplesPerSegment: Int) -> [Vec2] {
        let n = control.count
        guard n >= 4 else { return control }
        let k = max(1, samplesPerSegment)
        var out: [Vec2] = []
        out.reserveCapacity(n * k)
        for i in 0..<n {
            let p0 = control[(i - 1 + n) % n], p1 = control[i], p2 = control[(i + 1) % n], p3 = control[(i + 2) % n]
            for s in 0..<k {
                let t = Double(s) / Double(k)
                let t2 = t * t, t3 = t2 * t
                let a = p1 * 2
                let b = (p2 - p0) * t
                let c = (p0 * 2 - p1 * 5 + p2 * 4 - p3) * t2
                let d = (p1 * 3 - p0 - p2 * 3 + p3) * t3
                out.append((a + b + c + d) * 0.5)
            }
        }
        return out
    }
}

/// A small, thread-safe, least-recently-used cache of per-circuit data keyed by `RaceTrackID`. Building happens
/// outside the lock, so a slow build never blocks readers of other circuits.
final class TrackCache<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(id: RaceTrackID, value: Value)] = []
    let capacity: Int

    init(capacity: Int) { self.capacity = max(1, capacity) }

    func value(for id: RaceTrackID, make: () -> Value) -> Value {
        if let hit = lookup(id) { return hit }
        let made = make()
        lock.lock()
        defer { lock.unlock() }
        if let i = entries.firstIndex(where: { $0.id == id }) { return entries[i].value }   // built twice: keep one
        entries.append((id, made))
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        return made
    }

    private func lookup(_ id: RaceTrackID) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return nil }
        let entry = entries.remove(at: i)
        entries.append(entry)   // most recently used last
        return entry.value
    }
}

/// Starting grid: two columns, staggered rows behind the start line, in seat order.
public enum RaceGrid {
    /// Distance from the start line to the first row.
    public static let firstRow: Double = 26
    /// Distance between rows.
    public static let rowSpacing: Double = 34
    /// Sideways offset of each column from the centreline.
    public static let columnOffset: Double = 30

    /// Position and heading of grid slot `slot` (0 = pole position).
    public static func pose(slot: Int, track: Track) -> (position: Vec2, heading: Double) {
        let row = slot / 2
        let left = slot % 2 == 0
        // Stagger the right column a little further back, like a real grid.
        let distance = -(firstRow + Double(row) * rowSpacing + (left ? 0 : rowSpacing / 2))
        return track.pose(atDistance: distance, lateralOffset: left ? -columnOffset : columnOffset)
    }
}
