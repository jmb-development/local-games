import Foundation
import AppUI

// MARK: - The 3D board's maths
//
// Plain Swift (no RealityKit), so the layout and the camera are tested off the phone. The 3D board view
// (`Views/Board3DScene.swift`) only turns these numbers into entities.
//
// World: one scene unit is a centimetre. The placemat lies on the table at y = 0 with its top at `matTop`; the
// tiles stand on it. A board point (x 0...1 across, y 0...`Board.aspect` down the portrait box) sits at
// x = (x - 0.5) * `scale`, z = (y - aspect / 2) * `scale`, so the bottom of the old portrait board (the Napkin
// start) is the edge nearest the camera, which looks from +z toward -z.

/// The shape a space's tile is cut in. Colour is never the only cue: every common kind has its own outline.
public enum TileShape: String, Sendable, CaseIterable {
    /// A large folded napkin (rounded square): the start.
    case napkin
    /// A round disc.
    case disc
    /// A triangle, point away from the camera.
    case triangle
    /// A raised rounded cube.
    case cube
    /// A hexagon.
    case hexagon
    /// An octagon.
    case octagon
    /// A disc with a raised turntable ring.
    case turntable
    /// A square stood on its corner.
    case diamond
    /// A rounded square.
    case square
    /// A pentagon.
    case pentagon

    /// Polygon sides for the turned (lathe) shapes; nil for round or boxy ones.
    public var sides: Int? {
        switch self {
        case .triangle: return 3
        case .diamond: return 4
        case .pentagon: return 5
        case .hexagon: return 6
        case .octagon: return 8
        case .disc, .turntable, .napkin, .cube, .square: return nil
        }
    }
}

/// How a space looks in 3D: shape, colour, symbol and how tall the tile stands.
public struct TileStyle: Hashable, Sendable {
    public var shape: TileShape
    public var colour: HexColor
    /// Colour of the symbol printed on top (picked for contrast with `colour`).
    public var ink: HexColor
    public var symbol: String
    /// Radius of the tile, in centimetres.
    public var radius: Double
    /// Height of the tile above the mat, in centimetres.
    public var height: Double

    /// The style of `space`.
    public static func of(_ space: Space) -> TileStyle {
        let r = BoardLayout3D.tileRadius
        func style(_ shape: TileShape, _ colour: HexColor, radius: Double = r, height: Double = 0.9) -> TileStyle {
            let ink = colour.contrast(with: KitchenPalette.chalk) >= colour.contrast(with: KitchenPalette.rubber)
                ? KitchenPalette.chalk : KitchenPalette.rubber
            return TileStyle(shape: shape, colour: colour, ink: ink,
                             symbol: space.ingredient?.symbol ?? space.kind.symbol, radius: radius, height: height)
        }
        switch space.kind {
        case .start: return style(.napkin, KitchenPalette.chalk, radius: r * 1.3, height: 0.7)
        case .crumbs: return style(.disc, KitchenPalette.crust)
        case .spill: return style(.triangle, KitchenPalette.tomato, radius: r * 1.12)
        case .sugarCube: return style(.cube, KitchenPalette.chalk, radius: r * 0.92, height: 2.2)
        case .sugarBowl: return style(.disc, KitchenPalette.glazes[1], radius: r * 1.1)
        case .ingredient: return style(.hexagon, Self.colour(of: space.ingredient ?? .carrot))
        case .fortune: return style(.octagon, HexColor(0x8E6BB8))
        case .lazySusan: return style(.turntable, HexColor(0x3F9AA0), radius: r * 1.08)
        case .duel: return style(.diamond, HexColor(0x4A4440), radius: r * 1.12)
        case .toaster: return style(.square, KitchenPalette.steelBrushed)
        case .tipJar: return style(.pentagon, KitchenPalette.butter, radius: r * 1.05)
        }
    }

    /// An ingredient's colour (honey and cheese differ by shade as well as by symbol).
    public static func colour(of ingredient: Ingredient) -> HexColor {
        switch ingredient {
        case .carrot: return HexColor(0xE8833A)
        case .herbs: return KitchenPalette.leaf
        case .honey: return HexColor(0xC9861F)
        case .fish: return HexColor(0x5E93D1)
        case .cheese: return HexColor(0xF2D16B)
        case .egg: return KitchenPalette.ceramic
        }
    }
}

public enum BoardLayout3D {
    /// Centimetres per board width.
    public static let scale: Double = 70
    /// Default tile radius (cm). The closest two spaces are about 7.2 cm apart.
    public static let tileRadius: Double = 3.0
    /// The placemat's thickness: tiles stand on y = `matTop`.
    public static let matTop: Double = 0.6
    /// The placemat's half size (x, z) in cm, a little larger than the board box.
    public static let matHalf: (x: Double, z: Double) = (scale * 0.5 + 3, scale * Board.aspect * 0.5 + 3)
    /// Figurine scale (1 cm of the kit's 4.3 cm figure = this many cm): about 6 cm tall, 4 cm across the base.
    public static let figureUnit: Double = 1.4
    /// Radius of a figurine's base disc (the kit's base is 1.4 x its body).
    public static var figureBaseRadius: Double { 1.4 * figureUnit }
    /// A figurine's height (the kit's figure is about 4.3 cm at unit 1).
    public static var figureHeight: Double { 4.3 * figureUnit }

    /// Where a board point (x 0...1, y 0...aspect) lies on the table, at height `y`.
    public static func world(boardX x: Double, boardY y: Double, height: Double = 0) -> SIMD3<Double> {
        SIMD3((x - 0.5) * scale, height, (y - Board.aspect / 2) * scale)
    }

    /// The top centre of a space's tile.
    public static func position(of id: Int) -> SIMD3<Double> {
        let s = Board.space(id)
        return world(boardX: s.x, boardY: s.y, height: matTop + TileStyle.of(s).height)
    }

    /// Every path between two spaces, each once (the loop, the bridge, the shortcut).
    public static let connections: [(from: Int, to: Int)] = Board.spaces.flatMap { s in s.next.map { (from: s.id, to: $0) } }

    /// Where the `slot`-th of `count` pieces sharing a space stands, relative to the tile centre (x, z): alone in
    /// the middle, otherwise round a ring wide enough that bases don't overlap.
    public static func seatOffset(slot: Int, of count: Int) -> SIMD2<Double> {
        guard count > 1 else { return .zero }
        let radius = ringRadius(count)
        // The first piece stands nearest the camera, the rest go round.
        let angle = Double.pi / 2 + 2 * Double.pi * Double(slot % count) / Double(count)
        return SIMD2(cos(angle) * radius, sin(angle) * radius)
    }

    /// Radius of the ring `count` pieces stand on (chords between neighbours at least a base and a bit).
    public static func ringRadius(_ count: Int) -> Double {
        guard count > 1 else { return 0 }
        let chord = 2 * figureBaseRadius + 0.3
        return max(2.4, chord / (2 * sin(Double.pi / Double(count))))
    }

    /// Where a piece stands: the top of its tile plus its seat offset.
    public static func piecePosition(space: Int, slot: Int, of count: Int) -> SIMD3<Double> {
        let o = seatOffset(slot: slot, of: count)
        return position(of: space) + SIMD3(o.x, 0, o.y)
    }

    /// One hop from `a` to `b` at progress `t` (0...1): a parabola whose peak grows with the distance.
    public static func hop(from a: SIMD3<Double>, to b: SIMD3<Double>, t: Double) -> SIMD3<Double> {
        let u = min(max(t, 0), 1)
        let d = a - b
        let distance = (d.x * d.x + d.z * d.z).squareRoot()
        let peak = hopHeight(distance: distance)
        var p = a + (b - a) * u
        p.y += 4 * peak * u * (1 - u)
        return p
    }

    /// Peak height of a hop over `distance` cm: a skip for a neighbour, a real leap for the toaster.
    public static func hopHeight(distance: Double) -> Double { 2.6 + 0.22 * distance }

    /// How a step between two spaces is drawn.
    public enum PathKind: Sendable { case loop, bridge, shortcut }

    /// The Cutlery Bridge (fork to entry and across), the Sugar Bowl shortcut (fork to bowl to start), or the loop.
    public static func pathKind(from a: Int, to b: Int) -> PathKind {
        if a >= Board.bridgeEntry && a < Board.sugarBowlSpace { return .bridge }
        if a == Board.bridgeFork && b == Board.bridgeEntry { return .bridge }
        if a == Board.sugarBowlSpace || (a == Board.sugarFork && b == Board.sugarBowlSpace) { return .shortcut }
        return .loop
    }

    /// Whether `a` to `b` is one step along the board (the loop, the bridge or the shortcut).
    public static func isStep(from a: Int, to b: Int) -> Bool { Board.space(a).next.contains(b) }

    /// Each hop's duration along the host's `path`: every board step takes exactly `PartyBoard.stepTime` (the host
    /// gives the move hops x stepTime, so the piece never lands late, even on the longer bridge and shortcut
    /// steps); a jump that is not a step (the toaster's launch, a swap) takes `hopDuration(distance:)`.
    public static func hopDurations(path: [Int]) -> [Double] {
        zip(path, path.dropFirst()).map { a, b in
            if isStep(from: a, to: b) { return PartyBoard.stepTime }
            let d = position(of: a) - position(of: b)
            return hopDuration(distance: (d.x * d.x + d.z * d.z).squareRoot())
        }
    }

    /// How long a free hop of `distance` cm takes: one `PartyBoard.stepTime` for a neighbour, longer for big jumps.
    public static func hopDuration(distance: Double) -> Double {
        let neighbour = 10.0
        return distance <= neighbour * 1.3 ? PartyBoard.stepTime : min(1.1, PartyBoard.stepTime * (distance / neighbour).squareRoot() * 1.4)
    }

    /// Yaw (radians about +Y) that turns a figurine (built facing +X) toward `direction` (x, z).
    public static func yaw(facing direction: SIMD2<Double>) -> Double {
        guard direction.x * direction.x + direction.y * direction.y > 1e-9 else { return restYaw }
        return atan2(-direction.y, direction.x)
    }

    /// Standing still, pieces face the camera (+z).
    public static let restYaw = -Double.pi / 2

    /// Points that must be on screen to see the whole board: every tile's footprint and a piece's height.
    public static let overviewPoints: [SIMD3<Double>] = Board.spaces.flatMap { s -> [SIMD3<Double>] in
        let c = position(of: s.id)
        let r = TileStyle.of(s).radius
        return [c + SIMD3(-r, 0, -r), c + SIMD3(r, 0, -r), c + SIMD3(-r, 0, r), c + SIMD3(r, 0, r),
                c + SIMD3(0, figureHeight, 0)]
    }

    /// The centre of the board on the mat.
    public static var centre: SIMD3<Double> { SIMD3(0, matTop, 0) }
}

// MARK: - Camera

/// The part of the screen the board may use: the scene's size and the HUD that floats over its edges (points).
public struct BoardViewport: Hashable, Sendable {
    public var width: Double
    public var height: Double
    public var top: Double
    public var bottom: Double
    public var leading: Double
    public var trailing: Double

    public init(width: Double, height: Double, top: Double = 0, bottom: Double = 0, leading: Double = 0,
                trailing: Double = 0) {
        self.width = max(width, 1)
        self.height = max(height, 1)
        self.top = min(max(top, 0), self.height * 0.6)
        self.bottom = min(max(bottom, 0), self.height * 0.8 - self.top)
        self.leading = min(max(leading, 0), self.width * 0.4)
        self.trailing = min(max(trailing, 0), self.width * 0.4)
    }

    public var aspect: Double { width / height }

    /// The free area in normalised device coordinates (x and y in -1...1, +y up).
    public var region: (minX: Double, maxX: Double, minY: Double, maxY: Double) {
        (-1 + 2 * leading / width, 1 - 2 * trailing / width, -1 + 2 * bottom / height, 1 - 2 * top / height)
    }

    public var regionCentre: SIMD2<Double> {
        let r = region
        return SIMD2((r.minX + r.maxX) / 2, (r.minY + r.maxY) / 2)
    }
}

/// A tabletop camera: it looks at `target` from `distance` away, `elevation` degrees above the table, from the
/// +z side (yaw 0), with a vertical field of view of `fov` degrees.
public struct BoardCameraPose: Hashable, Sendable {
    public var target: SIMD3<Double>
    public var distance: Double
    public var elevation: Double
    public var fov: Double

    public init(target: SIMD3<Double>, distance: Double, elevation: Double, fov: Double = BoardCamera.fov) {
        self.target = target
        self.distance = distance
        self.elevation = elevation
        self.fov = fov
    }

    private var radians: Double { elevation * Double.pi / 180 }
    public var eye: SIMD3<Double> { target + SIMD3(0, sin(radians), cos(radians)) * distance }
    public var forward: SIMD3<Double> { SIMD3(0, -sin(radians), -cos(radians)) }
    public var up: SIMD3<Double> { SIMD3(0, cos(radians), -sin(radians)) }

    /// `p` in normalised device coordinates for `viewport` (nil when behind the camera).
    public func project(_ p: SIMD3<Double>, in viewport: BoardViewport) -> SIMD2<Double>? {
        let v = p - eye
        let depth = (v * forward).sum()
        guard depth > 0.1 else { return nil }
        let t = tan(fov * Double.pi / 360)
        return SIMD2(v.x / (depth * t * viewport.aspect), (v * up).sum() / (depth * t))
    }

    /// Straight-line blend of two poses (`t` 0 = `a`, 1 = `b`).
    public static func blend(_ a: BoardCameraPose, _ b: BoardCameraPose, _ t: Double) -> BoardCameraPose {
        let u = min(max(t, 0), 1)
        return BoardCameraPose(target: a.target + (b.target - a.target) * u,
                               distance: a.distance + (b.distance - a.distance) * u,
                               elevation: a.elevation + (b.elevation - a.elevation) * u,
                               fov: a.fov + (b.fov - a.fov) * u)
    }
}

public enum BoardCamera {
    /// Vertical field of view (degrees), inside the tabletop range (`AppTheme.TabletopCamera`).
    public static let fov: Double = 40
    /// Close follow shot: distance (cm) and elevation (degrees).
    public static let followDistance: Double = 75
    public static let followElevation: Double = 44
    /// Whole-board shot elevation (degrees).
    public static let overviewElevation: Double = 55
    /// Space left inside the free area round the whole board (fraction of the area's half size).
    public static let margin: Double = 0.05

    /// The close shot of `subject`, moved so the subject sits in the middle of the free area.
    public static func follow(_ subject: SIMD3<Double>, in viewport: BoardViewport,
                              distance: Double = followDistance, elevation: Double = followElevation) -> BoardCameraPose {
        let pose = BoardCameraPose(target: subject, distance: distance, elevation: elevation)
        return centred(pose, points: [subject], in: viewport)
    }

    /// The shot that shows every one of `points` inside the free area (with `margin`), as close as it can.
    public static func overview(_ points: [SIMD3<Double>] = BoardLayout3D.overviewPoints, in viewport: BoardViewport,
                                elevation: Double = overviewElevation) -> BoardCameraPose {
        guard !points.isEmpty else { return BoardCameraPose(target: .zero, distance: 100, elevation: elevation) }
        let centre = points.reduce(SIMD3<Double>.zero, +) / Double(points.count)
        var lo = 10.0, hi = 4000.0
        var best = centred(BoardCameraPose(target: centre, distance: hi, elevation: elevation), points: points, in: viewport)
        for _ in 0..<26 {
            let mid = (lo + hi) / 2
            let pose = centred(BoardCameraPose(target: centre, distance: mid, elevation: elevation), points: points,
                               in: viewport)
            if fits(points, pose, in: viewport, margin: margin) {
                best = pose
                hi = mid
            } else {
                lo = mid
            }
        }
        return best
    }

    /// Whether every point projects inside the free area, shrunk by `margin` of its half size.
    public static func fits(_ points: [SIMD3<Double>], _ pose: BoardCameraPose, in viewport: BoardViewport,
                            margin: Double = 0) -> Bool {
        let r = viewport.region
        let mx = (r.maxX - r.minX) / 2 * margin, my = (r.maxY - r.minY) / 2 * margin
        for p in points {
            guard let q = pose.project(p, in: viewport) else { return false }
            if q.x < r.minX + mx - 1e-9 || q.x > r.maxX - mx + 1e-9 || q.y < r.minY + my - 1e-9 || q.y > r.maxY - my + 1e-9 {
                return false
            }
        }
        return true
    }

    /// `pose` slid across the table (keeping its angle and distance) until the middle of `points`' screen
    /// bounds is the middle of the free area.
    public static func centred(_ pose: BoardCameraPose, points: [SIMD3<Double>], in viewport: BoardViewport) -> BoardCameraPose {
        let goal = viewport.regionCentre
        var p = pose
        func centreOf(_ pose: BoardCameraPose) -> SIMD2<Double>? {
            var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
            for point in points {
                guard let q = pose.project(point, in: viewport) else { return nil }
                minX = min(minX, q.x); maxX = max(maxX, q.x); minY = min(minY, q.y); maxY = max(maxY, q.y)
            }
            return SIMD2((minX + maxX) / 2, (minY + maxY) / 2)
        }
        let h = max(0.5, p.distance * 0.01)
        for _ in 0..<8 {
            guard let c = centreOf(p) else { return p }
            let error = c - goal
            if abs(error.x) < 1e-6 && abs(error.y) < 1e-6 { break }
            var px = p, pz = p
            px.target.x += h
            pz.target.z += h
            guard let cx = centreOf(px), let cz = centreOf(pz) else { return p }
            let dx = (cx.x - c.x) / h, dz = (cz.y - c.y) / h
            if abs(dx) > 1e-9 { p.target.x -= error.x / dx }
            if abs(dz) > 1e-9 { p.target.z -= error.y / dz }
        }
        return p
    }
}

/// What the camera shows, phase by phase: close on the moving piece, a little wider at a fork, pulled back to
/// show the table between turns and during a standoff. `zoom` 0 is the close follow shot, 1 the whole board.
public enum BoardCameraDirector {
    public static func autoZoom(phase: PartyBoard.Phase) -> Double {
        switch phase {
        case .moving: return 0
        case .event: return 0.12
        case .fork: return 0.3
        case .roll: return 0.55
        case .duel: return 0.85
        default: return 1
        }
    }

    /// The pose for `zoom` (0...1, smoothed) between following `subject` and the whole board.
    public static func pose(zoom: Double, subject: SIMD3<Double>?, overview: BoardCameraPose,
                            in viewport: BoardViewport) -> BoardCameraPose {
        guard let subject else { return overview }
        let z = min(max(zoom, 0), 1)
        let eased = z * z * (3 - 2 * z)
        if eased >= 1 { return overview }
        return BoardCameraPose.blend(BoardCamera.follow(subject, in: viewport), overview, eased)
    }

    /// Zoom after a pinch that has scaled by `magnification` (above 1 = fingers apart = closer) from `start`.
    public static func pinched(from start: Double, magnification: Double) -> Double {
        let m = max(magnification, 0.05)
        return min(max(start - log(m) * 1.1, 0), 1)
    }
}

// MARK: - Piece motion

/// A piece hopping through `points` one hop after another, starting at `start` (seconds on the view's clock).
/// Sampled every frame by the 3D board; plain maths so the timing is tested.
public struct HopPlan: Sendable {
    public var points: [SIMD3<Double>]
    public var start: Double
    /// Each hop's duration (`points.count - 1` entries).
    public let durations: [Double]

    /// `durations` (one per hop) override the distance-based timing, e.g. `BoardLayout3D.hopDurations(path:)`.
    public init(points: [SIMD3<Double>], start: Double, durations: [Double]? = nil) {
        self.points = points
        self.start = start
        if let durations, durations.count == max(0, points.count - 1) {
            self.durations = durations
            return
        }
        self.durations = zip(points, points.dropFirst()).map { a, b in
            let d = a - b
            return BoardLayout3D.hopDuration(distance: (d.x * d.x + d.z * d.z).squareRoot())
        }
    }

    public var total: Double { durations.reduce(0, +) }
    public var end: Double { start + total }

    public struct Sample: Equatable, Sendable {
        public var position: SIMD3<Double>
        /// Facing (radians about +Y): along the current hop, or toward the camera before and after.
        public var yaw: Double
        /// Hops finished so far.
        public var landed: Int
        public var done: Bool
    }

    public func sample(at time: Double) -> Sample {
        guard let first = points.first else {
            return Sample(position: .zero, yaw: BoardLayout3D.restYaw, landed: 0, done: true)
        }
        var t = time - start
        if t <= 0 || durations.isEmpty {
            return Sample(position: durations.isEmpty ? (points.last ?? first) : first, yaw: BoardLayout3D.restYaw,
                          landed: 0, done: durations.isEmpty)
        }
        for (i, d) in durations.enumerated() {
            if t < d {
                let a = points[i], b = points[i + 1]
                return Sample(position: BoardLayout3D.hop(from: a, to: b, t: t / d),
                              yaw: BoardLayout3D.yaw(facing: SIMD2(b.x - a.x, b.z - a.z)), landed: i, done: false)
            }
            t -= d
        }
        return Sample(position: points[points.count - 1], yaw: BoardLayout3D.restYaw, landed: durations.count, done: true)
    }
}
