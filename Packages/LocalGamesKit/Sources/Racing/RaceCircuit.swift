import Foundation
import RealtimeKit

/// The circuit a race is run on, exactly as the host sends it: the centreline, road width, boost pads, item
/// boxes, name, symbol, difficulty and look.
///
/// The host builds it once per match (`local(_:)`: from the classic table or `TrackGenerator`) and simulates on
/// it; every phone draws and predicts on the copy it received, so a host and a client on different builds always
/// race the same road. It crosses the wire in small `Chunk`s, one riding on each public view in turn
/// (`Racing.circuitChunk`), so no single snapshot grows past the unreliable channel's size. Until the whole
/// circuit has arrived a phone shows (and predicts on) its own local build of the same track id, which is
/// identical whenever both phones run the same build; hosts that predate this send no chunks at all, and the
/// local build is then all there is.
///
/// Every number is kept in tenths of a unit (colours in 1/255), so what is sent is exactly what the host uses:
/// both sides build bit-identical `Track`s from the same integers.
public struct RaceCircuit: Sendable, Hashable {
    /// A pad or box position along the road.
    public struct Spot: Hashable, Sendable {
        /// Centreline distance.
        public let distance: Double
        /// Sideways offset (positive = right of travel).
        public let lateral: Double

        public init(distance: Double, lateral: Double) {
            self.distance = RaceCircuit.quantized(distance)
            self.lateral = RaceCircuit.quantized(lateral)
        }
    }

    /// The circuit's id (names caches and seeds the scenery; the geometry below is what counts).
    public let id: RaceTrackID
    public let name: String
    /// SF Symbol shown next to the name.
    public let symbol: String
    /// 0 (gentle) ... 1 (twisty), as `TrackStats.difficulty`.
    public let difficulty: Double
    public let theme: RaceTheme
    public let halfWidth: Double
    /// The closed centreline, start/finish line first, in driving order.
    public let points: [Vec2]
    public let pads: [Spot]
    public let boxes: [Spot]
    /// The kitchen set pieces on the road: spoon ramps, butter slicks, steaks, meatballs and bread loaf hills
    /// (`RaceFeatures`). Empty on circuits from hosts that predate them.
    public let features: [RaceFeature]
    /// A checksum of everything above (sent with every chunk, so pieces of two circuits are never mixed).
    public let key: Int
    /// The circuit cut up for the wire (built once).
    public let chunks: [Chunk]

    public init(id: RaceTrackID, name: String, symbol: String, difficulty: Double, theme: RaceTheme,
                halfWidth: Double, points: [Vec2], pads: [Spot], boxes: [Spot], features: [RaceFeature] = []) {
        let name = String(name.prefix(Self.maxText)), symbol = String(symbol.prefix(Self.maxText))
        let difficulty = difficulty.isFinite ? (min(max(difficulty, 0), 1) * 100).rounded() / 100 : 0
        let theme = theme.quantized
        let halfWidth = Self.quantized(max(1, halfWidth))
        let points = points.map { Vec2(Self.quantized($0.x), Self.quantized($0.y)) }
        let meta = Meta(id: id, name: name, symbol: symbol, difficulty: difficulty, theme: theme.wireInts,
                        halfWidth: Self.tenths(halfWidth), pointCount: points.count)
        let spots = [pads.count] + Self.spotInts(pads) + Self.spotInts(boxes)
        let pointInts = points.flatMap { [Self.tenths($0.x), Self.tenths($0.y)] }
        let featureInts = Self.featureInts(features)
        let key = Self.checksum(meta: meta, spots: spots, points: pointInts, features: featureInts)
        self.id = id
        self.name = name
        self.symbol = symbol
        self.difficulty = difficulty
        self.theme = theme
        self.halfWidth = halfWidth
        self.points = points
        self.pads = pads
        self.boxes = boxes
        self.features = features
        self.key = key
        self.chunks = Self.cut(key: key, meta: meta, spots: spots, points: pointInts, features: featureInts)
    }

    /// "Easy", "Medium" or "Tricky".
    public var difficultyLabel: String {
        difficulty < TrackStats.mediumFrom ? "Easy" : difficulty < TrackStats.trickyFrom ? "Medium" : "Tricky"
    }

    public static func == (a: RaceCircuit, b: RaceCircuit) -> Bool {
        a.key == b.key && a.id == b.id && a.halfWidth == b.halfWidth && a.points == b.points && a.pads == b.pads
            && a.boxes == b.boxes && a.name == b.name && a.symbol == b.symbol && a.theme == b.theme
            && a.difficulty == b.difficulty && a.features == b.features
    }

    public func hash(into hasher: inout Hasher) { hasher.combine(key) }

    // MARK: Building

    /// The circuit for `id` built on this phone: the classic table or the generator, with pads and boxes placed
    /// by `RaceCourse`. Cached; the host races on this, and a client shows it until the host's copy arrives.
    public static func local(_ id: RaceTrackID) -> RaceCircuit {
        switch id {
        case let .classic(index):
            let n = RaceTracks.count
            return classics[((index % n) + n) % n]
        case .generated:
            return generatedCache.value(for: id) { build(RaceTracks.info(id)) }
        }
    }

    private static let classics: [RaceCircuit] = RaceTracks.all.map(build)
    private static let generatedCache = TrackCache<RaceCircuit>(capacity: 8)

    /// Quantises `info`'s centreline and places the pads and boxes on the quantised road.
    static func build(_ info: RaceTrackInfo) -> RaceCircuit {
        let points = info.track.centerline.points.map { Vec2(quantized($0.x), quantized($0.y)) }
        let track = Track(points, halfWidth: quantized(info.track.halfWidth))
        let placed = RaceCourse(id: info.id, track: track)
        var pads = placed.pads.map { Spot(distance: $0.distance, lateral: $0.lateral) }
        var boxes = placed.boxes.map { Spot(distance: $0.distance, lateral: $0.lateral) }
        if case let .classic(slot) = info.id, let scene = RaceScenes.scene(slot: slot) {
            // A scene: its own set pieces where it put them, and pads and boxes only where karts can reach them.
            let rules = RaceSceneCourse(scene: scene, track: track)
            pads = RaceScenes.keepReachable(pads, scene: rules)
            boxes = RaceScenes.keepReachable(boxes, scene: rules)
            return RaceCircuit(id: info.id, name: info.name, symbol: info.symbol, difficulty: info.stats.difficulty,
                               theme: info.theme, halfWidth: track.halfWidth, points: points, pads: pads,
                               boxes: boxes, features: RaceScenes.features(scene, track: track))
        }
        return RaceCircuit(id: info.id, name: info.name, symbol: info.symbol, difficulty: info.stats.difficulty,
                           theme: info.theme, halfWidth: track.halfWidth, points: points, pads: pads, boxes: boxes,
                           features: RaceFeatures.place(id: info.id, track: track, pads: pads, boxes: boxes))
    }

    // MARK: Received copies

    /// Remembers a circuit received from a host, so a race screen rebuilt mid-race has it at once.
    public static func remember(_ circuit: RaceCircuit) {
        receivedStore.store(circuit, for: circuit.id)
    }

    /// The circuit most recently received from a host for `id`, if any.
    public static func received(_ id: RaceTrackID) -> RaceCircuit? {
        receivedStore.lookup(id)
    }

    private static let receivedStore = TrackCache<RaceCircuit>(capacity: 4)

    // MARK: Wire format

    /// Longest name or symbol carried.
    static let maxText = 60
    /// Centreline points per chunk (about 200 bytes of JSON each).
    public static let pointsPerChunk = 16

    /// Tenths of a unit, as sent (non-finite values become 0; huge ones are clamped).
    static func tenths(_ v: Double) -> Int {
        guard v.isFinite else { return 0 }
        return Int((min(max(v, -1e8), 1e8) * 10).rounded())
    }

    /// `v` rounded to the nearest tenth, exactly as it comes out of the wire.
    public static func quantized(_ v: Double) -> Double { Double(tenths(v)) / 10 }

    static func spotInts(_ spots: [Spot]) -> [Int] {
        spots.flatMap { [tenths($0.distance), tenths($0.lateral)] }
    }

    /// `[kind, distance, lateral, ...]`, distances in tenths.
    static func featureInts(_ features: [RaceFeature]) -> [Int] {
        features.flatMap { [$0.rawKind, tenths($0.distance), tenths($0.lateral)] }
    }

    /// Most set pieces a circuit carries (a corrupt or hostile chunk can't make a phone place thousands).
    static let maxFeatures = 40

    /// The first chunk: everything but the geometry.
    public struct Meta: Codable, Equatable, Sendable {
        public var id: RaceTrackID
        public var name: String
        public var symbol: String
        public var difficulty: Double
        /// `RaceTheme.wireInts`.
        public var theme: [Int]
        /// Tenths.
        public var halfWidth: Int
        public var pointCount: Int

        enum CodingKeys: String, CodingKey {
            case id, name = "nm", symbol = "sy", difficulty = "df", theme = "th", halfWidth = "hw", pointCount = "pc"
        }
    }

    /// One piece of a circuit. Chunk 0 carries `meta`; chunk 1 the pads and boxes (`[padCount, d, l, d, l, ...]`
    /// in tenths, pads first); the rest carry `pointsPerChunk` centreline points each (`[x, y, dx, dy, ...]` in
    /// tenths: the first point absolute, then each relative to the one before, which keeps the numbers short).
    /// A circuit with kitchen set pieces adds one last chunk carrying only `features` (`[kind, d, l, ...]`, in
    /// tenths). A phone that predates set pieces can't make that chunk add up and keeps racing on its own build
    /// of the track (which has none either), so nothing needs a version bump.
    public struct Chunk: Codable, Equatable, Sendable {
        public var key: Int
        public var index: Int
        public var count: Int
        public var meta: Meta?
        public var data: [Int]?
        /// The set pieces (only on the features chunk).
        public var features: [Int]? = nil

        enum CodingKeys: String, CodingKey {
            case key = "k", index = "i", count = "n", meta = "m", data = "d", features = "f"
        }
    }

    /// A 32-bit FNV-1a checksum of every number and string of the circuit.
    static func checksum(meta: Meta, spots: [Int], points: [Int], features: [Int] = []) -> Int {
        var h: UInt32 = 2_166_136_261
        func mixInt(_ v: Int) {
            var x = UInt64(bitPattern: Int64(v))
            for _ in 0..<8 {
                h = (h ^ UInt32(x & 0xFF)) &* 16_777_619
                x >>= 8
            }
        }
        func mixText(_ s: String) {
            for byte in s.utf8 { h = (h ^ UInt32(byte)) &* 16_777_619 }
            mixInt(-1)
        }
        mixInt(meta.id.wireValue)
        mixText(meta.name)
        mixText(meta.symbol)
        mixInt(meta.difficulty.isFinite ? Int((min(max(meta.difficulty, 0), 1) * 100).rounded()) : 0)
        for v in meta.theme { mixInt(v) }
        mixInt(meta.halfWidth)
        mixInt(meta.pointCount)
        for v in spots { mixInt(v) }
        for v in points { mixInt(v) }
        // Only circuits that have set pieces mix them in, so a circuit without any keeps its old checksum.
        if !features.isEmpty {
            mixInt(-2)
            for v in features { mixInt(v) }
        }
        return Int(h)
    }

    static func cut(key: Int, meta: Meta, spots: [Int], points: [Int], features: [Int] = []) -> [Chunk] {
        let perChunk = pointsPerChunk * 2
        let pointChunks = (points.count + perChunk - 1) / perChunk
        let count = 2 + pointChunks + (features.isEmpty ? 0 : 1)
        var chunks = [Chunk(key: key, index: 0, count: count, meta: meta, data: nil),
                      Chunk(key: key, index: 1, count: count, meta: nil, data: spots)]
        for c in 0..<pointChunks {
            let start = c * perChunk
            let slice = Array(points[start..<min(start + perChunk, points.count)])
            var data: [Int] = []
            data.reserveCapacity(slice.count)
            for i in stride(from: 0, to: slice.count - 1, by: 2) {
                if i == 0 {
                    data += [slice[0], slice[1]]
                } else {
                    data += [slice[i] - slice[i - 2], slice[i + 1] - slice[i - 1]]
                }
            }
            chunks.append(Chunk(key: key, index: 2 + c, count: count, meta: nil, data: data))
        }
        if !features.isEmpty {
            chunks.append(Chunk(key: key, index: count - 1, count: count, meta: nil, data: nil, features: features))
        }
        return chunks
    }

    /// Rebuilds a circuit from a complete set of chunks (any order); nil if they are incomplete, inconsistent or
    /// don't add up to their checksum.
    public init?(chunks: [Chunk]) {
        guard let first = chunks.first, first.count >= 2, first.count <= 1000 else { return nil }
        var byIndex = [Chunk?](repeating: nil, count: first.count)
        for c in chunks {
            guard c.key == first.key, c.count == first.count, byIndex.indices.contains(c.index) else { return nil }
            byIndex[c.index] = c
        }
        guard byIndex.allSatisfy({ $0 != nil }), let meta = byIndex[0]?.meta, let spots = byIndex[1]?.data,
              let padCount = spots.first, padCount >= 0, spots.count % 2 == 1, padCount * 2 <= spots.count - 1,
              meta.pointCount >= 3 else { return nil }
        let featureChunks = byIndex.filter { $0?.features != nil }
        guard featureChunks.count <= 1, byIndex[0]?.features == nil, byIndex[1]?.features == nil else { return nil }
        let featureData = featureChunks.first??.features ?? []
        guard featureData.count % 3 == 0, featureData.count / 3 <= Self.maxFeatures else { return nil }
        var points: [Vec2] = []
        points.reserveCapacity(meta.pointCount)
        for c in byIndex.dropFirst(2) where c?.features == nil {
            guard let data = c?.data, data.count % 2 == 0 else { return nil }
            var x = 0, y = 0
            for i in stride(from: 0, to: data.count, by: 2) {
                if i == 0 {
                    x = data[0]; y = data[1]
                } else {
                    x &+= data[i]; y &+= data[i + 1]
                }
                points.append(Vec2(Double(x) / 10, Double(y) / 10))
            }
        }
        guard points.count == meta.pointCount else { return nil }
        func makeSpots(_ ints: ArraySlice<Int>) -> [Spot] {
            stride(from: ints.startIndex, to: ints.endIndex - 1, by: 2).map {
                Spot(distance: Double(ints[$0]) / 10, lateral: Double(ints[$0 + 1]) / 10)
            }
        }
        let body = spots.dropFirst()
        let padEnd = body.startIndex + padCount * 2
        self.init(id: meta.id, name: meta.name, symbol: meta.symbol, difficulty: meta.difficulty,
                  theme: RaceTheme(wireInts: meta.theme), halfWidth: Double(meta.halfWidth) / 10, points: points,
                  pads: makeSpots(body[body.startIndex..<padEnd]), boxes: makeSpots(body[padEnd...]),
                  features: stride(from: 0, to: featureData.count, by: 3).map {
                      RaceFeature(rawKind: featureData[$0], distance: Double(featureData[$0 + 1]) / 10,
                                  lateral: Double(featureData[$0 + 2]) / 10)
                  })
        guard key == first.key else { return nil }
    }
}

/// Encoded as its chunks (so the host's state round-trips exactly like the wire).
extension RaceCircuit: Codable {
    public init(from decoder: Decoder) throws {
        let chunks = try decoder.singleValueContainer().decode([Chunk].self)
        guard let circuit = RaceCircuit(chunks: chunks) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Incomplete or corrupt circuit"))
        }
        self = circuit
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(chunks)
    }
}

/// Collects a circuit's chunks as they arrive (any order, with losses and repeats) and hands back the circuit
/// once every piece is in. Chunks of a different circuit start a fresh collection.
public struct RaceCircuitAssembler: Sendable {
    private var key: Int?
    private var parts: [Int: RaceCircuit.Chunk] = [:]
    /// The last circuit completed.
    public private(set) var completed: RaceCircuit?

    public init() {}

    /// Adds `chunk`; returns the circuit when this chunk completes one (nil otherwise, or when it was already
    /// complete).
    public mutating func add(_ chunk: RaceCircuit.Chunk) -> RaceCircuit? {
        if let completed, completed.key == chunk.key { return nil }
        guard chunk.count >= 2, chunk.count <= 1000, chunk.index >= 0, chunk.index < chunk.count else { return nil }
        if key != chunk.key {
            key = chunk.key
            parts = [:]
        }
        parts[chunk.index] = chunk
        guard parts.count >= chunk.count else { return nil }
        guard let circuit = RaceCircuit(chunks: Array(parts.values)) else {
            parts = [:]   // inconsistent pieces: start over
            return nil
        }
        completed = circuit
        parts = [:]
        return circuit
    }
}

// MARK: - Theme on the wire

extension RaceTheme {
    /// The colours as `0xRRGGBB` integers (road, kerb, kerbAlt, ground, groundAlt, barrier, prop, propAlt, sky),
    /// then the pattern and props raw values.
    var wireInts: [Int] {
        [road, kerb, kerbAlt, ground, groundAlt, barrier, prop, propAlt, sky].map(\.hex) + [pattern.rawValue, props.rawValue]
    }

    /// The theme from `wireInts` (missing colours fall back to the meadow look; unknown patterns and props too,
    /// so a newer host's look never breaks an older phone).
    init(wireInts v: [Int]) {
        let m = RaceTheme.meadow
        func color(_ i: Int, _ fallback: RaceRGB) -> RaceRGB { i < v.count ? RaceRGB(hex: v[i]) : fallback }
        self.init(road: color(0, m.road), kerb: color(1, m.kerb), kerbAlt: color(2, m.kerbAlt),
                  ground: color(3, m.ground), groundAlt: color(4, m.groundAlt), barrier: color(5, m.barrier),
                  prop: color(6, m.prop), propAlt: color(7, m.propAlt), sky: color(8, m.sky),
                  pattern: v.count > 9 ? Pattern(rawValue: v[9]) ?? .stripes : .stripes,
                  props: v.count > 10 ? Props(rawValue: v[10]) ?? .trees : .trees)
    }

    /// The same theme with every colour rounded to 1/255, exactly as it comes out of the wire.
    var quantized: RaceTheme { RaceTheme(wireInts: wireInts) }
}

extension RaceRGB {
    /// `0xRRGGBB`.
    var hex: Int {
        func byte(_ c: Double) -> Int { c.isFinite ? Int((min(max(c, 0), 1) * 255).rounded()) : 0 }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    init(hex: Int) {
        let v = max(0, hex)
        self.init(Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}
