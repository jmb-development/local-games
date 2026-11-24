import Foundation
import RealtimeKit

/// A colour as plain RGB components (0...1), so themes live in the platform-free game logic and both views turn
/// them into their own colour types.
public struct RaceRGB: Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    /// The same colour lightened toward white (positive `amount`, up to 1) or darkened toward black (negative).
    public func shaded(_ amount: Double) -> RaceRGB {
        let a = min(max(amount, -1), 1)
        func mix(_ c: Double) -> Double { a >= 0 ? c + (1 - c) * a : c * (1 + a) }
        return RaceRGB(mix(r), mix(g), mix(b))
    }
}

/// How a circuit looks: road, kerbs, ground pattern and the giant household props around it. Purely visual; the
/// 2D and 3D views both read it so every circuit feels like its own place.
public struct RaceTheme: Hashable, Sendable {
    /// The pattern printed on the ground around the road.
    public enum Pattern: Int, Hashable, Sendable {
        /// Mown stripes (lawns, carpets, wood grain).
        case stripes
        /// A tablecloth or picnic-blanket check.
        case checks
        /// Square tiles with grout lines (kitchens, bathrooms).
        case tiles
    }

    /// The scenery dotted around the circuit in the 3D view.
    public enum Props: Int, Hashable, Sendable {
        case trees, cups, blocks, books, bubbles, candy
    }

    public var road: RaceRGB
    public var kerb: RaceRGB
    public var kerbAlt: RaceRGB
    public var ground: RaceRGB
    public var groundAlt: RaceRGB
    public var barrier: RaceRGB
    public var prop: RaceRGB
    public var propAlt: RaceRGB
    public var sky: RaceRGB
    public var pattern: Pattern
    public var props: Props

    public init(road: RaceRGB, kerb: RaceRGB, kerbAlt: RaceRGB = RaceRGB(0.96, 0.96, 0.96), ground: RaceRGB,
                groundAlt: RaceRGB? = nil, barrier: RaceRGB, prop: RaceRGB, propAlt: RaceRGB,
                sky: RaceRGB = RaceRGB(0.55, 0.78, 0.95), pattern: Pattern, props: Props) {
        self.road = road; self.kerb = kerb; self.kerbAlt = kerbAlt; self.ground = ground
        self.groundAlt = groundAlt ?? ground.shaded(-0.07)
        self.barrier = barrier; self.prop = prop; self.propAlt = propAlt; self.sky = sky
        self.pattern = pattern; self.props = props
    }

    /// The original look: green grass, grey asphalt, red and white kerbs, trees.
    public static let meadow = RaceTheme(
        road: RaceRGB(0.27, 0.28, 0.31), kerb: RaceRGB(0.86, 0.22, 0.2), ground: RaceRGB(0.36, 0.62, 0.32),
        groundAlt: RaceRGB(0.33, 0.58, 0.29), barrier: RaceRGB(0.2, 0.4, 0.85), prop: RaceRGB(0.18, 0.45, 0.22),
        propAlt: RaceRGB(0.45, 0.3, 0.18), pattern: .stripes, props: .trees)

    /// Looks for generated circuits (picked by seed), so they read as "somewhere new" too.
    static let generatedLooks: [RaceTheme] = [
        meadow,
        RaceTheme(road: RaceRGB(0.3, 0.27, 0.27), kerb: RaceRGB(0.95, 0.6, 0.15), ground: RaceRGB(0.55, 0.7, 0.3),
                  barrier: RaceRGB(0.85, 0.35, 0.2), prop: RaceRGB(0.3, 0.55, 0.2), propAlt: RaceRGB(0.5, 0.33, 0.2),
                  sky: RaceRGB(0.98, 0.8, 0.62), pattern: .stripes, props: .trees),
        RaceTheme(road: RaceRGB(0.25, 0.27, 0.35), kerb: RaceRGB(0.35, 0.55, 0.95), ground: RaceRGB(0.82, 0.88, 0.92),
                  barrier: RaceRGB(0.3, 0.5, 0.9), prop: RaceRGB(0.95, 0.97, 1), propAlt: RaceRGB(0.6, 0.75, 0.95),
                  sky: RaceRGB(0.7, 0.82, 0.95), pattern: .tiles, props: .bubbles),
        RaceTheme(road: RaceRGB(0.33, 0.25, 0.3), kerb: RaceRGB(0.95, 0.45, 0.7), ground: RaceRGB(0.97, 0.85, 0.6),
                  barrier: RaceRGB(0.6, 0.35, 0.85), prop: RaceRGB(0.95, 0.4, 0.55), propAlt: RaceRGB(0.4, 0.75, 0.9),
                  sky: RaceRGB(0.75, 0.88, 0.98), pattern: .checks, props: .candy),
    ]
}

/// A circuit: one of the hand-authored classics or a generated one, as built on this phone (from the table below,
/// or by running `TrackGenerator` on the seed). The host races on its own build and sends the result to everyone
/// (`RaceCircuit`), so phones on different builds still share one road.
public struct RaceTrackInfo: Sendable {
    /// Sent in the public view.
    public let id: RaceTrackID
    /// Friendly name shown in the HUD.
    public let name: String
    /// SF Symbol shown next to the name.
    public let symbol: String
    /// Colours and scenery.
    public let theme: RaceTheme
    /// The circuit. The start/finish line is at `centerline.points[0]`; cars drive in point order.
    public let track: Track
    /// Corners, straights and difficulty.
    public let stats: TrackStats

    public init(id: RaceTrackID, name: String, symbol: String, theme: RaceTheme = .meadow, track: Track) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.theme = theme
        self.track = track
        self.stats = TrackStats(track: track)
    }
}

/// Every circuit: twelve hand-made classics (each a giant household or toy setting) plus any number generated from
/// a seed. Coordinates are world units (roughly points at zoom 1), y-down; the classics are driven clockwise on
/// screen.
public enum RaceTracks {
    /// Half the road width on every circuit (the road is 140 units wide; a car is 26 long).
    public static let halfWidth: Double = 70

    /// Every classic circuit, indexed by id, with the scene tracks in the slots they have taken over
    /// (`RaceScenes.slots`).
    public static let all: [RaceTrackInfo] = classics.map { info in
        guard case let .classic(slot) = info.id, let scene = RaceScenes.scene(slot: slot) else { return info }
        return RaceScenes.info(scene)
    } + RaceScenes.all.filter { $0.slot >= classics.count }.sorted { $0.slot < $1.slot }.map(RaceScenes.info)

    /// The twelve hand-made classic circuits, by id (before any scene takes a slot).
    static let classics: [RaceTrackInfo] = [
        RaceTrackInfo(id: 0, name: "Breakfast Table Loop", symbol: "cup.and.saucer.fill", theme: Themes.breakfast,
                      track: Track.oval(center: .zero, radiusX: 900, radiusY: 520, segments: 72, halfWidth: halfWidth)),
        RaceTrackInfo(id: 1, name: "Cutlery Drawer Chicane", symbol: "fork.knife", theme: Themes.cutlery,
                      track: easedTrack(chicaneParkControl)),
        RaceTrackInfo(id: 2, name: "Cookie Jar Valley", symbol: "birthday.cake.fill", theme: Themes.cookie,
                      track: easedTrack(loopValleyControl)),
        RaceTrackInfo(id: 3, name: "Sink-Side Circuit", symbol: "drop.fill", theme: Themes.sink,
                      track: filletedTrack(Layouts.sinkSide)),
        RaceTrackInfo(id: 4, name: "Toy Box Hairpins", symbol: "teddybear.fill", theme: Themes.toyBox,
                      track: filletedTrack(Layouts.toyBox)),
        RaceTrackInfo(id: 5, name: "Garden Patio Sweepers", symbol: "leaf.fill", theme: Themes.patio,
                      track: filletedTrack(Layouts.patio)),
        RaceTrackInfo(id: 6, name: "Bubble Bath Speedway", symbol: "bathtub.fill", theme: Themes.bath,
                      track: filletedTrack(Layouts.bath)),
        RaceTrackInfo(id: 7, name: "Bookshelf Run", symbol: "books.vertical.fill", theme: Themes.bookshelf,
                      track: filletedTrack(Layouts.bookshelf)),
        RaceTrackInfo(id: 8, name: "Fridge Door Dash", symbol: "refrigerator.fill", theme: Themes.fridge,
                      track: filletedTrack(Layouts.fridge)),
        RaceTrackInfo(id: 9, name: "Lunchbox Wiggle", symbol: "takeoutbag.and.cup.and.straw.fill", theme: Themes.lunchbox,
                      track: filletedTrack(Layouts.lunchbox)),
        RaceTrackInfo(id: 10, name: "Picnic Blanket Ring", symbol: "basket.fill", theme: Themes.picnic,
                      track: filletedTrack(Layouts.picnic)),
        RaceTrackInfo(id: 11, name: "Building Block Bends", symbol: "square.stack.3d.up.fill", theme: Themes.blocks,
                      track: filletedTrack(Layouts.blocks)),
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

    /// One match in `classicShare` is raced on a classic circuit (the rest get a freshly generated one).
    public static let classicShare = 2

    /// The circuit for a new match, drawn from the match's random generator: half the races are on a classic
    /// (each equally likely), the rest on a generated circuit.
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
        let looks = RaceTheme.generatedLooks
        let theme = looks[Int(seed % UInt32(looks.count))]
        return RaceTrackInfo(id: .generated(seed: seed), name: name, symbol: symbol, theme: theme, track: track)
    }

    // MARK: Checks

    /// Every rule classic circuit `info` breaks (empty when it is a good circuit): the generator's geometry rules
    /// (tightest radius, at most two hairpins, and parts of the lap that are far apart along the road staying well
    /// apart in space, so the road never crosses or touches itself and its grass never reaches another section),
    /// a lap of 3000–8000 units, and a starting grid that sits on gentle road (the generator's stricter start
    /// straight would rule out the round Breakfast Table Loop).
    public static func violations(of info: RaceTrackInfo) -> [String] {
        let track = info.track
        let points = track.centerline.sample(count: max(40, Int((track.length / TrackGenerator.spacing).rounded())))
        var problems: [String] = []
        if !(3000...8000).contains(track.length) { problems.append("length \(Int(track.length))") }
        let radius = TrackGenerator.minimumRadius(points)
        if radius < TrackGenerator.minRadius { problems.append("radius \(Int(radius))") }
        if info.stats.hairpins > TrackGenerator.maxHairpins { problems.append("\(info.stats.hairpins) hairpins") }
        let gap = TrackGenerator.closestApproach(points)
        if gap < TrackGenerator.separation { problems.append("sections \(Int(gap)) apart") }
        let k = TrackGenerator.curvatures(points)
        let n = points.count
        let ds = track.length / Double(n)
        let behind = Int((180 / ds).rounded(.up)), ahead = Int((60 / ds).rounded(.up))
        if (-behind...ahead).contains(where: { abs(k[(($0 % n) + n) % n]) >= 1 / 180 }) {
            problems.append("start is in a corner")
        }
        return problems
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

    /// A circuit drawn as a polygon with every corner rounded off by a circular arc of its own radius.
    struct Layout {
        /// Polygon corners in driving order (clockwise on screen).
        var corners: [Vec2]
        /// Arc radius at each corner.
        var radii: [Double]
        /// Where the start line sits along the first edge (`corners[0]` to `corners[1]`), 0...1.
        var start: Double = 0.5
    }

    /// The hand-drawn layouts of classics 3–11.
    enum Layouts {
        /// A wide kidney: a long top straight, sweeping ends and a notch in the bottom where the plug hole is.
        static let sinkSide = Layout(
            corners: [Vec2(-1000, -500), Vec2(1000, -500), Vec2(1000, 450), Vec2(260, 450), Vec2(0, 150),
                      Vec2(-260, 450), Vec2(-1000, 450)],
            radii: [260, 260, 250, 200, 190, 200, 250])
        /// Two tight hairpins stacked like a zig-zag of toy track, then a long sweep home.
        static let toyBox = Layout(
            corners: [Vec2(-800, -800), Vec2(500, -800), Vec2(500, -460), Vec2(-250, -460), Vec2(-250, -120),
                      Vec2(700, -120), Vec2(700, 600), Vec2(-800, 600)],
            radii: [250, 170, 170, 170, 170, 190, 230, 250], start: 0.4)
        /// Big, open bends all the way round: a flat-out flowing lap.
        static let patio = Layout(
            corners: [Vec2(-900, -700), Vec2(600, -800), Vec2(1300, -100), Vec2(900, 700), Vec2(-300, 800),
                      Vec2(-1200, 200)],
            radii: [480, 480, 430, 480, 520, 430], start: 0.45)
        /// A stadium: two very long straights and two big round ends.
        static let bath = Layout(
            corners: [Vec2(-1150, -450), Vec2(1150, -450), Vec2(1150, 450), Vec2(-1150, 450)],
            radii: [400, 400, 400, 400])
        /// An L-shaped lap of square corners, like running round the shelves.
        static let bookshelf = Layout(
            corners: [Vec2(-900, -700), Vec2(900, -700), Vec2(900, -100), Vec2(100, -100), Vec2(100, 700),
                      Vec2(-900, 700)],
            radii: [210, 200, 200, 180, 200, 210])
        /// Tall and narrow with a quick jink halfway down the right-hand side.
        static let fridge = Layout(
            corners: [Vec2(-520, -1000), Vec2(520, -1000), Vec2(520, -250), Vec2(240, 80), Vec2(240, 1000),
                      Vec2(-520, 1000)],
            radii: [250, 250, 300, 300, 240, 250])
        /// A wide box with a zig-zag of esses along the bottom.
        static let lunchbox = Layout(
            corners: [Vec2(-900, -600), Vec2(900, -600), Vec2(900, 500), Vec2(600, 500), Vec2(300, 150),
                      Vec2(0, 500), Vec2(-300, 150), Vec2(-600, 500), Vec2(-900, 500)],
            radii: [250, 250, 160, 160, 150, 150, 150, 160, 160])
        /// A big rounded triangle: a long back straight and three generous corners.
        static let picnic = Layout(
            corners: [Vec2(-1100, -500), Vec2(1100, -500), Vec2(300, 700)],
            radii: [330, 300, 340])
        /// A staircase of square corners down one side, then a long way back.
        static let blocks = Layout(
            corners: [Vec2(-1000, -800), Vec2(-200, -800), Vec2(-200, -450), Vec2(400, -450), Vec2(400, -100),
                      Vec2(1000, -100), Vec2(1000, 700), Vec2(-1000, 700)],
            radii: [220, 160, 160, 160, 160, 200, 220, 220], start: 0.6)
    }

    static func filletedTrack(_ layout: Layout) -> Track {
        Track(filleted(layout.corners, radii: layout.radii, start: layout.start), halfWidth: halfWidth)
    }

    /// The Catmull–Rom circuit through `control`, evenly resampled and with any bend tighter than the generator's
    /// minimum radius eased open (`TrackGenerator.relaxed`; straights and the start line are left alone).
    static func easedTrack(_ control: [Vec2]) -> Track {
        let line = Polyline(catmullRom(control, samplesPerSegment: 8), closed: true)
        let even = line.sample(count: max(40, Int((line.length / TrackGenerator.spacing).rounded())))
        return Track(TrackGenerator.relaxed(even, toRadius: TrackGenerator.minRadius + 10), halfWidth: halfWidth)
    }

    /// Samples a closed path through `corners` with each corner replaced by a circular arc of radius `radii[i]`
    /// (straight edges between), evenly every ~`spacing` units, starting at fraction `start` along the first
    /// edge. Arcs are built by repeated bisection (only `+ - * /` and square roots), so every device builds
    /// bit-identical points.
    static func filleted(_ corners: [Vec2], radii: [Double], start: Double = 0.5, spacing: Double = 30) -> [Vec2] {
        let n = corners.count
        guard n >= 3, radii.count == n else { return corners }
        // Each corner's arc as a run of points from where it leaves the incoming edge to where it joins the next.
        var arcs: [[Vec2]] = []
        for i in 0..<n {
            let p = corners[(i - 1 + n) % n], c = corners[i], q = corners[(i + 1) % n]
            let d1 = (c - p).normalized, d2 = (q - c).normalized
            let cosT = d1.dot(d2), sinT = d1.cross(d2)
            guard abs(sinT) > 1e-9, 1 + cosT > 1e-9 else { arcs.append([c]); continue }
            let r = max(1, radii[i])
            let t = r * abs(sinT) / (1 + cosT)   // r · tan(θ/2)
            let a = c - d1 * t, b = c + d2 * t
            let centre = a + d1.perpendicular * (sinT > 0 ? r : -r)   // a right turn bends round a centre on the right
            var arc = [a - centre, b - centre]
            while (arc[0] - arc[1]).length > spacing * 0.5 {
                var finer: [Vec2] = [arc[0]]
                for k in 1..<arc.count {
                    finer.append((arc[k - 1] + arc[k]).normalized * r)
                    finer.append(arc[k])
                }
                arc = finer
            }
            arcs.append(arc.map { $0 + centre })
        }
        let s = corners[0] + (corners[1] - corners[0]) * min(max(start, 0), 1)
        var path: [Vec2] = [s]
        for k in 1...n { path += arcs[k % n] }
        let line = Polyline(path, closed: true)
        return line.sample(count: max(40, Int((line.length / spacing).rounded())))
    }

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

    /// The look of each classic.
    enum Themes {
        static let breakfast = RaceTheme(
            road: RaceRGB(0.55, 0.36, 0.22), kerb: RaceRGB(0.95, 0.78, 0.25), ground: RaceRGB(0.97, 0.93, 0.85),
            groundAlt: RaceRGB(0.9, 0.42, 0.38), barrier: RaceRGB(0.95, 0.6, 0.2), prop: RaceRGB(0.98, 0.98, 0.96),
            propAlt: RaceRGB(0.95, 0.55, 0.25), sky: RaceRGB(1, 0.9, 0.7), pattern: .checks, props: .cups)
        static let cutlery = RaceTheme(
            road: RaceRGB(0.45, 0.48, 0.52), kerb: RaceRGB(0.2, 0.55, 0.85), ground: RaceRGB(0.25, 0.45, 0.4),
            barrier: RaceRGB(0.8, 0.82, 0.86), prop: RaceRGB(0.85, 0.87, 0.9), propAlt: RaceRGB(0.55, 0.4, 0.28),
            sky: RaceRGB(0.75, 0.82, 0.88), pattern: .stripes, props: .blocks)
        static let cookie = RaceTheme(
            road: RaceRGB(0.36, 0.22, 0.16), kerb: RaceRGB(0.95, 0.45, 0.6), ground: RaceRGB(0.85, 0.66, 0.42),
            barrier: RaceRGB(0.55, 0.3, 0.75), prop: RaceRGB(0.75, 0.5, 0.28), propAlt: RaceRGB(0.35, 0.2, 0.12),
            sky: RaceRGB(0.95, 0.85, 0.75), pattern: .stripes, props: .candy)
        static let sink = RaceTheme(
            road: RaceRGB(0.3, 0.35, 0.42), kerb: RaceRGB(0.25, 0.65, 0.9), ground: RaceRGB(0.9, 0.94, 0.97),
            groundAlt: RaceRGB(0.72, 0.82, 0.9), barrier: RaceRGB(0.3, 0.6, 0.85), prop: RaceRGB(0.95, 0.97, 1),
            propAlt: RaceRGB(0.45, 0.75, 0.95), sky: RaceRGB(0.75, 0.88, 0.97), pattern: .tiles, props: .bubbles)
        static let toyBox = RaceTheme(
            road: RaceRGB(0.22, 0.4, 0.75), kerb: RaceRGB(0.98, 0.8, 0.15), ground: RaceRGB(0.55, 0.42, 0.7),
            barrier: RaceRGB(0.95, 0.35, 0.3), prop: RaceRGB(0.95, 0.35, 0.3), propAlt: RaceRGB(0.3, 0.75, 0.4),
            sky: RaceRGB(0.85, 0.8, 0.95), pattern: .stripes, props: .blocks)
        static let patio = RaceTheme(
            road: RaceRGB(0.7, 0.42, 0.3), kerb: RaceRGB(0.95, 0.95, 0.9), kerbAlt: RaceRGB(0.4, 0.6, 0.3),
            ground: RaceRGB(0.4, 0.66, 0.32), barrier: RaceRGB(0.55, 0.38, 0.25), prop: RaceRGB(0.2, 0.5, 0.22),
            propAlt: RaceRGB(0.5, 0.33, 0.2), pattern: .stripes, props: .trees)
        static let bath = RaceTheme(
            road: RaceRGB(0.4, 0.5, 0.6), kerb: RaceRGB(0.98, 0.6, 0.75), ground: RaceRGB(0.8, 0.93, 0.95),
            groundAlt: RaceRGB(0.7, 0.88, 0.92), barrier: RaceRGB(0.98, 0.85, 0.3), prop: RaceRGB(0.97, 0.99, 1),
            propAlt: RaceRGB(0.98, 0.85, 0.3), sky: RaceRGB(0.8, 0.92, 0.98), pattern: .tiles, props: .bubbles)
        static let bookshelf = RaceTheme(
            road: RaceRGB(0.3, 0.28, 0.3), kerb: RaceRGB(0.85, 0.25, 0.25), kerbAlt: RaceRGB(0.95, 0.9, 0.75),
            ground: RaceRGB(0.55, 0.38, 0.24), barrier: RaceRGB(0.3, 0.45, 0.75), prop: RaceRGB(0.3, 0.45, 0.75),
            propAlt: RaceRGB(0.85, 0.3, 0.25), sky: RaceRGB(0.9, 0.85, 0.75), pattern: .stripes, props: .books)
        static let fridge = RaceTheme(
            road: RaceRGB(0.2, 0.38, 0.42), kerb: RaceRGB(0.4, 0.8, 0.95), ground: RaceRGB(0.92, 0.95, 0.97),
            groundAlt: RaceRGB(0.86, 0.9, 0.94), barrier: RaceRGB(0.55, 0.8, 0.95), prop: RaceRGB(0.95, 0.5, 0.3),
            propAlt: RaceRGB(0.4, 0.75, 0.35), sky: RaceRGB(0.82, 0.92, 0.98), pattern: .tiles, props: .cups)
        static let lunchbox = RaceTheme(
            road: RaceRGB(0.32, 0.3, 0.3), kerb: RaceRGB(0.95, 0.55, 0.15), ground: RaceRGB(0.96, 0.84, 0.45),
            barrier: RaceRGB(0.3, 0.65, 0.4), prop: RaceRGB(0.4, 0.7, 0.3), propAlt: RaceRGB(0.9, 0.3, 0.25),
            sky: RaceRGB(0.75, 0.88, 0.98), pattern: .checks, props: .candy)
        static let picnic = RaceTheme(
            road: RaceRGB(0.33, 0.33, 0.35), kerb: RaceRGB(0.9, 0.25, 0.25), ground: RaceRGB(0.45, 0.7, 0.35),
            groundAlt: RaceRGB(0.38, 0.62, 0.3), barrier: RaceRGB(0.9, 0.25, 0.25), prop: RaceRGB(0.2, 0.5, 0.22),
            propAlt: RaceRGB(0.5, 0.33, 0.2), pattern: .checks, props: .trees)
        static let blocks = RaceTheme(
            road: RaceRGB(0.75, 0.22, 0.22), kerb: RaceRGB(0.98, 0.85, 0.2), ground: RaceRGB(0.35, 0.55, 0.8),
            groundAlt: RaceRGB(0.32, 0.5, 0.75), barrier: RaceRGB(0.98, 0.85, 0.2), prop: RaceRGB(0.3, 0.75, 0.4),
            propAlt: RaceRGB(0.98, 0.6, 0.2), sky: RaceRGB(0.85, 0.9, 0.98), pattern: .tiles, props: .blocks)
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

    /// Puts `value` in for `id` (replacing any older one).
    func store(_ value: Value, for id: RaceTrackID) {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll { $0.id == id }
        entries.append((id, value))
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
    }

    /// The value for `id`, if cached (and marks it most recently used).
    func lookup(_ id: RaceTrackID) -> Value? {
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
