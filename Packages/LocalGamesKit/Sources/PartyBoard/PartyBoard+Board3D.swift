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
    /// Figurine scale (1 cm of the kit's 4.3 cm figure = this many cm): about 6.9 cm tall, 4.5 cm across the base
    /// (as big as six can be while a crowd of six still stands round its own tile).
    public static let figureUnit: Double = 1.6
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
//
// Why the old camera lost the pieces, worked out for the smallest supported phone (iPhone SE 2nd/3rd generation,
// 375 x 667 pt, portrait, no Dynamic Island; status bar 20 pt + inline navigation bar 44 pt on top, no home
// indicator) with the board's HUD measured from its layout:
//
//   top    = 64 (bars) + 4 + seat strip 50-77 + 8 + status row 44 + 8 air      ~ 196 pt (about 286 with a toast)
//   bottom = action bar: Roll 60, recipe 70, fork ~130, standoff ~150, + 8 + 8  ~  84-170 pt
//   free   = 375 x ~387 pt (roll), 375 x ~310 (fork), 375 x ~290 (event with its toast)
//   (before this change the Tip Jar and whole-board button, ~60 x 92 pt, also floated in its bottom-trailing
//   corner, over space 23 in the whole-board shot).
//
// Vertical field of view 40 degrees, so at camera distance d the whole screen is 2 d tan 20 = 0.73 d cm tall and
// 0.73 d x 375 / 667 = 0.41 d cm wide at the subject; the free area is 0.55 of that height and all of the width.
//
//   Old close shot: d = 75 cm, centred on the mover's feet. The free area is 15 cm either side of the subject
//   (12 cm on 375 x 812 and 393 x 852 phones, whose free areas are taller but no wider). The subject followed the
//   piece through a critically damped spring (omega 5) and the pose was then eased again (rate 7). A hop is
//   ~10 cm in 0.22 s (45 cm/s), so in steady motion the camera trails by 2 v / omega + v / 7 = 18 + 6.5 = 25 cm.
//   25 > 15: on any move of three or more hops along a row the moving piece ran out of the side of the screen,
//   and its die with it. That is the "doesn't frame the characters" the owner saw.
//   Old in-between shots (roll, fork, event) blended the close shot toward the overview by zoom; at the roll
//   (zoom 0.55) 16 of the 30 spaces were outside the free area, and the other players' pieces with them, with no
//   cue at all. The bottom-trailing tools covered space 23 in the whole-board shot.
//   Old whole-board shot on the SE: d = 211 cm, a figure 15-19 pt wide, 11-16 pt tall. Too small to be the shot
//   the board rests on between turns.
//
// What the camera does now (`BoardShot`, `BoardCamera.framing`, `BoardCameraDirector`, `BoardCameraSpring`):
//
//   - Every phase frames a set of points instead of chasing one: the roller with its name card and up to three
//     spaces ahead at the roll, every space of the hop path and the top of every hop arc (die above the head
//     included) while moving, the fork tile and both branches with their labels at a fork, the last hop and the
//     landing tile (room for a crowd of six) at an event, the whole board at a standoff and between rounds. The
//     pose is the closest one, never nearer than 75 cm, that fits them all inside the free area with an 8%
//     margin. It is worked out once per change (phase, path, HUD size), never per frame, and holds still while
//     the piece hops, so the piece can no longer outrun it.
//   - Readable first: a shot may not pull back past `BoardCamera.readableDistance` (figures 44 pt tall before
//     the tilt; 143 cm on the SE, 183 cm on a 393 x 852 phone). The roll and fork shots drop road ahead until
//     they fit; a move too long for one still shot pans instead, easing between windows that each hold one
//     space behind and two ahead, on the hop's own clock, so it cannot lag (checked every 1/60 s of every move
//     in the tests).
//   - The elevation rises from 44 degrees (close) to 55 (whole board) with the distance, inside the tabletop rules.
//   - The shown pose follows the wanted one on an exact critically damped spring (omega 4.2, about 1 s, no
//     overshoot, the same at 60 and 120 Hz), so turns, the toast and the bar changing height glide the shot.
//   - The whole-board button now sits beside the action bar (inside the measured bottom inset) and the Tip Jar
//     in the status row, so no HUD piece floats over the free area. `BoardViewport.blocked` remains for any
//     that ever has to.
//   - Pieces outside the free area (other players during a close shot, anyone under the HUD) get an edge cue:
//     their avatar on the nearest edge of the free area, pointing at them (`BoardViewport.edgeCue`).
//
// Sizes now on the SE (figure 6.9 cm, base 4.5 cm; base width on screen): close shot (one to two hops, events)
// about 56 pt; roll at least 29 pt; three hops at least 33 pt; six hops at least 25 pt, panning where needed;
// whole board 23 pt at the near edge (it was 19). On a 393 x 852 phone: close 63, roll 26 to 40, six hops 28,
// whole board 28. See `PartyBoardBoard3DTests.testShotsKeepPiecesReadableOnTheSmallestPhone`.

/// The part of the screen the board may use: the scene's size and the HUD that floats over its edges (points).
public struct BoardViewport: Hashable, Sendable {
    /// A rectangle in points, origin top-leading, y down (a HUD control floating inside the free area).
    public struct Rect: Hashable, Sendable {
        public var minX: Double
        public var minY: Double
        public var maxX: Double
        public var maxY: Double

        public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
            self.minX = min(minX, maxX)
            self.minY = min(minY, maxY)
            self.maxX = max(minX, maxX)
            self.maxY = max(minY, maxY)
        }

        public func contains(_ p: SIMD2<Double>, pad: Double = 0) -> Bool {
            p.x >= minX - pad && p.x <= maxX + pad && p.y >= minY - pad && p.y <= maxY + pad
        }
    }

    public var width: Double
    public var height: Double
    public var top: Double
    public var bottom: Double
    public var leading: Double
    public var trailing: Double
    /// HUD pieces floating inside the free area (the Tip Jar and the whole-board button): nothing is framed under them.
    public var blocked: [Rect]

    public init(width: Double, height: Double, top: Double = 0, bottom: Double = 0, leading: Double = 0,
                trailing: Double = 0, blocked: [Rect] = []) {
        self.width = max(width, 1)
        self.height = max(height, 1)
        self.top = min(max(top, 0), self.height * 0.6)
        self.bottom = min(max(bottom, 0), self.height * 0.8 - self.top)
        self.leading = min(max(leading, 0), self.width * 0.4)
        self.trailing = min(max(trailing, 0), self.width * 0.4)
        self.blocked = blocked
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

    /// The free area in points (origin top-leading).
    public var freeRect: Rect {
        Rect(minX: leading, minY: top, maxX: width - trailing, maxY: height - bottom)
    }

    /// A point in normalised device coordinates, in points.
    public func points(_ ndc: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2((ndc.x + 1) / 2 * width, (1 - ndc.y) / 2 * height)
    }

    /// Whether a point (normalised device coordinates) lies under one of the `blocked` HUD pieces.
    public func isBlocked(_ ndc: SIMD2<Double>, pad: Double = 0) -> Bool {
        guard !blocked.isEmpty else { return false }
        let p = points(ndc)
        return blocked.contains { $0.contains(p, pad: pad) }
    }

    /// Where to show a cue for a piece that projects to `ndc` (nil: behind the camera): nil while it stands inside
    /// the free area, `inset` points clear of its edges and of the blocked pieces; otherwise the nearest spot on
    /// the free area's edge (`inset` inside it, never under a blocked piece) and the direction toward the piece.
    public func edgeCue(for ndc: SIMD2<Double>?, inset: Double) -> BoardEdgeCue? {
        let free = freeRect
        let p = ndc.map(points) ?? SIMD2(width / 2, height * 2)
        let inner = Rect(minX: free.minX + inset, minY: free.minY + inset, maxX: free.maxX - inset, maxY: free.maxY - inset)
        if inner.contains(p) && !blocked.contains(where: { $0.contains(p, pad: inset * 0.5) }) { return nil }
        var spot = SIMD2(min(max(p.x, inner.minX), inner.maxX), min(max(p.y, inner.minY), inner.maxY))
        for b in blocked where b.contains(spot, pad: inset) {
            // Step out of the HUD piece the short way: above it, or beside it toward the middle.
            let up = spot.y - (b.minY - inset), side = spot.x - (b.minX - inset)
            if up <= side { spot.y = max(inner.minY, b.minY - inset) } else { spot.x = max(inner.minX, b.minX - inset) }
        }
        let d = p - spot
        let angle = (d.x * d.x + d.y * d.y) < 1e-6 ? Double.pi / 2 : atan2(d.y, d.x)
        return BoardEdgeCue(x: spot.x, y: spot.y, angle: angle)
    }
}

/// A marker on the edge of the free area for a piece the camera does not show: where it sits (points, origin
/// top-leading) and the direction toward the piece (radians, screen axes, y down).
public struct BoardEdgeCue: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var angle: Double

    public init(x: Double, y: Double, angle: Double) {
        self.x = x
        self.y = y
        self.angle = angle
    }

    /// Rounded to `step` points and 15 degrees, so a slowly gliding camera only updates the HUD now and then.
    public func quantised(step: Double = 6) -> BoardEdgeCue {
        let a = (angle / (Double.pi / 12)).rounded() * (Double.pi / 12)
        return BoardEdgeCue(x: (x / step).rounded() * step, y: (y / step).rounded() * step, angle: a)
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
    /// The closest shot: distance (cm) and elevation (degrees).
    public static let followDistance: Double = 75
    public static let followElevation: Double = 44
    /// Whole-board shot elevation (degrees).
    public static let overviewElevation: Double = 55
    /// Space left inside the free area round the whole board (fraction of the area's half size).
    public static let margin: Double = 0.05
    /// Space left round a framed shot (a little more than the whole board: hop arcs sit between the sample points).
    public static let shotMargin: Double = 0.08

    /// A figure this tall on screen (points, before the tilt foreshortens it) still reads at a glance.
    public static let readableFigure: Double = 44

    /// The farthest a framed shot may pull back and still show figures `readableFigure` tall on this screen.
    public static func readableDistance(in viewport: BoardViewport) -> Double {
        viewport.height * BoardLayout3D.figureHeight / (2 * tan(fov * Double.pi / 360) * readableFigure)
    }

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

    /// The elevation for a shot `distance` away: the close shot's 44 degrees, rising to the whole board's 55 as the
    /// shot widens to `overview`'s distance.
    public static func elevation(forDistance distance: Double, overview: BoardCameraPose) -> Double {
        let span = max(overview.distance - followDistance, 1)
        let t = min(max((distance - followDistance) / span, 0), 1)
        return followElevation + (overviewElevation - followElevation) * t
    }

    /// The closest shot (never nearer than `closest`) that shows every one of `points` inside the free area with
    /// `margin`, clear of the blocked HUD pieces, centred on them. Its elevation follows `elevation(forDistance:)`.
    public static func framing(_ points: [SIMD3<Double>], in viewport: BoardViewport, overview: BoardCameraPose,
                               closest: Double = followDistance, margin: Double = shotMargin) -> BoardCameraPose {
        guard !points.isEmpty else { return overview }
        let centre = points.reduce(SIMD3<Double>.zero, +) / Double(points.count)
        func pose(_ d: Double) -> BoardCameraPose {
            centred(BoardCameraPose(target: centre, distance: d, elevation: elevation(forDistance: d, overview: overview)),
                    points: points, in: viewport)
        }
        let near = pose(closest)
        if fits(points, near, in: viewport, margin: margin) { return near }
        var lo = closest, hi = max(overview.distance * 2, closest * 2)
        var best = pose(hi)
        guard fits(points, best, in: viewport, margin: margin) else { return best }
        for _ in 0..<18 {
            let mid = (lo + hi) / 2
            let p = pose(mid)
            if fits(points, p, in: viewport, margin: margin) {
                best = p
                hi = mid
            } else {
                lo = mid
            }
        }
        return best
    }

    /// Whether every point projects inside the free area, shrunk by `margin` of its half size, and outside the
    /// blocked HUD pieces.
    public static func fits(_ points: [SIMD3<Double>], _ pose: BoardCameraPose, in viewport: BoardViewport,
                            margin: Double = 0) -> Bool {
        let r = viewport.region
        let mx = (r.maxX - r.minX) / 2 * margin, my = (r.maxY - r.minY) / 2 * margin
        let pad = (viewport.height - viewport.top - viewport.bottom) / 2 * margin
        for p in points {
            guard let q = pose.project(p, in: viewport) else { return false }
            if q.x < r.minX + mx - 1e-9 || q.x > r.maxX - mx + 1e-9 || q.y < r.minY + my - 1e-9 || q.y > r.maxY - my + 1e-9 {
                return false
            }
            if viewport.isBlocked(q, pad: pad) { return false }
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

/// The points each kind of shot must keep on screen (scene centimetres). Plain maths, tested off the phone.
public enum BoardShot {
    /// Above a piece's tile: the figure, then the die floating and bouncing over its head while it moves.
    public static let dieTop: Double = 7.6
    /// The roller's name card over its head: centre height above the head, half width and half height.
    public static let badge: (lift: Double, halfWidth: Double, halfHeight: Double) = (5.5, 5.4, 1.8)
    /// A fork option's floating label: height over the tile, half width and half height.
    public static let label: (lift: Double, halfWidth: Double, halfHeight: Double) = (6.5, 8, 1.6)
    /// Spaces of the road ahead shown at the roll (fewer if that would make the pieces too small).
    public static let rollAhead = 3
    /// Spaces past each fork option shown at a fork (fewer if that would make the pieces too small).
    public static let forkAhead = 2
    /// While a long move pans: spaces behind and ahead of the hop in flight kept in the shot.
    public static let panBehind = 1
    public static let panAhead = 2

    /// Room round a tile for a crowd of pieces (six on one space stand on a ring this far out, bases included).
    public static var crowdRadius: Double { BoardLayout3D.ringRadius(6) + BoardLayout3D.figureBaseRadius }

    /// A square footprint of half size `radius` round `centre` and a column `height` tall above it.
    public static func column(_ centre: SIMD3<Double>, radius: Double, height: Double) -> [SIMD3<Double>] {
        let r = radius
        return [centre + SIMD3(-r, 0, -r), centre + SIMD3(r, 0, -r), centre + SIMD3(-r, 0, r), centre + SIMD3(r, 0, r),
                centre + SIMD3(0, height, 0)]
    }

    /// A space's tile with room for whoever stands on it (`crowd`: the full ring for six pieces).
    public static func space(_ id: Int, crowd: Bool = false, headroom: Double = BoardLayout3D.figureHeight) -> [SIMD3<Double>] {
        let r = crowd ? max(crowdRadius, TileStyle.of(Board.space(id)).radius) : TileStyle.of(Board.space(id)).radius + 0.6
        return column(BoardLayout3D.position(of: id), radius: r, height: headroom)
    }

    /// Spaces reachable in up to `steps` steps from `from` along every branch (not `from` itself), nearest first.
    public static func ahead(of from: Int, steps: Int) -> [Int] {
        var out: [Int] = []
        var frontier = [from]
        var seen: Set<Int> = [from]
        for _ in 0..<max(steps, 0) {
            var next: [Int] = []
            for s in frontier {
                for n in Board.space(s).next where !seen.contains(n) {
                    seen.insert(n)
                    next.append(n)
                }
            }
            out += next
            frontier = next
        }
        return out
    }

    /// The roll: the roller with its name card, and the road ahead.
    public static func roll(mover: Int, ahead steps: Int = rollAhead) -> [SIMD3<Double>] {
        let head = BoardLayout3D.position(of: mover) + SIMD3(0, BoardLayout3D.figureHeight, 0)
        let b = badge
        var points = space(mover, crowd: true, headroom: BoardLayout3D.figureHeight + b.lift + b.halfHeight)
        points += [head + SIMD3(-b.halfWidth, b.lift + b.halfHeight, 0), head + SIMD3(b.halfWidth, b.lift + b.halfHeight, 0),
                   head + SIMD3(-b.halfWidth, b.lift - b.halfHeight, 0), head + SIMD3(b.halfWidth, b.lift - b.halfHeight, 0)]
        for id in ahead(of: mover, steps: steps) { points += space(id) }
        return points
    }

    /// A move along `path`: every space on it, the top of every hop's arc with the figure and its die above it,
    /// and room for a crowd where it starts and lands.
    public static func move(path: [Int]) -> [SIMD3<Double>] {
        guard let first = path.first, let last = path.last else { return [] }
        let top = BoardLayout3D.figureHeight + dieTop
        var points = space(first, crowd: true, headroom: top) + space(last, crowd: true, headroom: top)
        for id in path.dropFirst().dropLast() { points += space(id, headroom: top) }
        for (a, b) in zip(path, path.dropFirst()) {
            let pa = BoardLayout3D.position(of: a), pb = BoardLayout3D.position(of: b)
            let apex = BoardLayout3D.hop(from: pa, to: pb, t: 0.5)
            points += column(apex, radius: BoardLayout3D.figureBaseRadius, height: top)
        }
        return points
    }

    /// A fork: the fork's tile with the piece on it, both options with their labels, and a little of each branch.
    public static func fork(from: Int, options: [Int], ahead steps: Int = forkAhead) -> [SIMD3<Double>] {
        var points = space(from, crowd: true, headroom: BoardLayout3D.figureHeight + dieTop)
        let l = label
        for option in options {
            let p = BoardLayout3D.position(of: option)
            points += space(option)
            points += [p + SIMD3(-l.halfWidth, l.lift + l.halfHeight, 0), p + SIMD3(l.halfWidth, l.lift + l.halfHeight, 0),
                       p + SIMD3(-l.halfWidth, l.lift - l.halfHeight, 0), p + SIMD3(l.halfWidth, l.lift - l.halfHeight, 0)]
            for id in ahead(of: option, steps: steps) { points += space(id) }
        }
        return points
    }

    /// What happens on a space: the last hop that got the piece there (the toaster's leap, a swap) and the
    /// landing tile, with room for the pulse and the crumbs.
    public static func event(mover: Int, path: [Int]) -> [SIMD3<Double>] {
        var points = space(mover, crowd: true, headroom: BoardLayout3D.figureHeight + dieTop)
        let hop = Array(path.suffix(2))
        if hop.count == 2 && hop[0] != hop[1] { points += move(path: hop) }
        return points
    }
}

/// What the camera shows, phase by phase (see the notes at the top of this section).
public enum BoardCameraDirector {
    /// The automatic shot for a phase: the whole board when there is nothing in particular to frame (a standoff,
    /// between rounds). A move too long to frame with readable pieces returns the shot of its start here; the
    /// board then pans along it (`moveWindows`, `panned`).
    public static func shot(phase: PartyBoard.Phase, moverSpace: Int?, path: [Int], forkFrom: Int?, forkOptions: [Int]?,
                            overview: BoardCameraPose, in viewport: BoardViewport) -> BoardCameraPose {
        guard let mover = moverSpace else { return overview }
        let readable = BoardCamera.readableDistance(in: viewport)
        func frame(_ points: [SIMD3<Double>]) -> BoardCameraPose {
            BoardCamera.framing(points, in: viewport, overview: overview)
        }
        /// The first of `candidates` (widest first) that keeps the pieces readable, else the last.
        func firstReadable(_ candidates: [[SIMD3<Double>]]) -> BoardCameraPose {
            var pose = overview
            for points in candidates {
                pose = frame(points)
                if pose.distance <= readable { return pose }
            }
            return pose
        }
        switch phase {
        case .roll:
            return firstReadable((0...BoardShot.rollAhead).reversed().map { BoardShot.roll(mover: mover, ahead: $0) })
        case .moving:
            guard path.count > 1 else { return frame(BoardShot.event(mover: mover, path: [])) }
            return moveShot(path: path, overview: overview, in: viewport)
                ?? moveWindows(path: path, overview: overview, in: viewport).first ?? overview
        case .fork:
            let from = forkFrom ?? mover, options = forkOptions ?? []
            return firstReadable((0...BoardShot.forkAhead).reversed().map { BoardShot.fork(from: from, options: options, ahead: $0) })
        case .event:
            return frame(BoardShot.event(mover: mover, path: path))
        default:
            return overview
        }
    }

    /// The one still shot of a whole move, or nil when the move is too long for it with readable pieces.
    public static func moveShot(path: [Int], overview: BoardCameraPose, in viewport: BoardViewport) -> BoardCameraPose? {
        let pose = BoardCamera.framing(BoardShot.move(path: path), in: viewport, overview: overview)
        return pose.distance <= BoardCamera.readableDistance(in: viewport) ? pose : nil
    }

    /// For a long move: one shot per space reached (index i once i hops have landed), each framing the spaces from
    /// `panBehind` behind to `panAhead` ahead of it with the arcs between them. Consecutive shots share the hop
    /// between them, so blending from one to the next keeps the flying piece in view.
    public static func moveWindows(path: [Int], overview: BoardCameraPose, in viewport: BoardViewport) -> [BoardCameraPose] {
        guard path.count > 1 else { return [] }
        return path.indices.map { i in
            let lo = max(0, i - BoardShot.panBehind), hi = min(path.count - 1, i + BoardShot.panAhead)
            return BoardCamera.framing(BoardShot.move(path: Array(path[lo...hi])), in: viewport, overview: overview)
        }
    }

    /// The panning shot `progress` (0...1) through the hop after `landed` hops: eased from one window to the next.
    public static func panned(_ windows: [BoardCameraPose], landed: Int, progress: Double) -> BoardCameraPose? {
        guard let last = windows.last else { return nil }
        guard landed >= 0, landed + 1 < windows.count else { return last }
        let u = min(max(progress, 0), 1)
        return BoardCameraPose.blend(windows[landed], windows[landed + 1], u * u * (3 - 2 * u))
    }

    /// The player's own zoom (0 the automatic shot ... 1 the whole board), eased.
    public static func pose(zoom: Double, shot: BoardCameraPose, overview: BoardCameraPose) -> BoardCameraPose {
        let z = min(max(zoom, 0), 1)
        let eased = z * z * (3 - 2 * z)
        if eased <= 0 { return shot }
        if eased >= 1 { return overview }
        return BoardCameraPose.blend(shot, overview, eased)
    }

    /// Zoom after a pinch that has scaled by `magnification` (above 1 = fingers apart = closer) from `start`.
    public static func pinched(from start: Double, magnification: Double) -> Double {
        let m = max(magnification, 0.05)
        return min(max(start - log(m) * 1.1, 0), 1)
    }
}

/// The shown camera pose easing toward the wanted one: an exact critically damped spring per parameter (target,
/// distance, elevation), so it never overshoots and is the same at any frame rate.
public struct BoardCameraSpring: Sendable {
    /// About one second to settle.
    public static let omega: Double = 4.2

    public private(set) var pose: BoardCameraPose?
    private var targetVelocity = SIMD3<Double>.zero
    private var distanceVelocity: Double = 0
    private var elevationVelocity: Double = 0

    public init() {}

    /// Jumps straight to `pose`, at rest.
    public mutating func reset(to pose: BoardCameraPose?) {
        self.pose = pose
        targetVelocity = .zero
        distanceVelocity = 0
        elevationVelocity = 0
    }

    /// Advances by `dt` seconds toward `goal` and returns the pose to show.
    @discardableResult
    public mutating func step(toward goal: BoardCameraPose, dt: Double, omega: Double = BoardCameraSpring.omega) -> BoardCameraPose {
        guard var p = pose else {
            reset(to: goal)
            return goal
        }
        let t = max(dt, 0)
        let e = exp(-omega * t)
        // x(t) = g + (d + (v + w d) t) e^-wt,  v(t) = (v - w (v + w d) t) e^-wt, with d = x - g.
        func advance(_ x: inout Double, _ v: inout Double, _ g: Double) {
            let d = x - g, k = v + omega * d
            x = g + (d + k * t) * e
            v = (v - omega * k * t) * e
        }
        let d = p.target - goal.target, k = targetVelocity + d * omega
        p.target = goal.target + (d + k * t) * e
        targetVelocity = (targetVelocity - k * (omega * t)) * e
        advance(&p.distance, &distanceVelocity, goal.distance)
        advance(&p.elevation, &elevationVelocity, goal.elevation)
        p.fov = goal.fov
        pose = p
        return p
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
        /// How far through the hop in flight (0...1; 0 before the first and 1 once done).
        public var progress: Double = 0
    }

    public func sample(at time: Double) -> Sample {
        guard let first = points.first else {
            return Sample(position: .zero, yaw: BoardLayout3D.restYaw, landed: 0, done: true)
        }
        var t = time - start
        if t <= 0 || durations.isEmpty {
            return Sample(position: durations.isEmpty ? (points.last ?? first) : first, yaw: BoardLayout3D.restYaw,
                          landed: 0, done: durations.isEmpty, progress: durations.isEmpty ? 1 : 0)
        }
        for (i, d) in durations.enumerated() {
            if t < d {
                let a = points[i], b = points[i + 1]
                return Sample(position: BoardLayout3D.hop(from: a, to: b, t: t / d),
                              yaw: BoardLayout3D.yaw(facing: SIMD2(b.x - a.x, b.z - a.z)), landed: i, done: false,
                              progress: t / d)
            }
            t -= d
        }
        return Sample(position: points[points.count - 1], yaw: BoardLayout3D.restYaw, landed: durations.count, done: true,
                      progress: 1)
    }
}

// MARK: - Piece weight

/// How a figurine gives with its hops, so it reads as a solid toy with weight (`AppTheme.Motion.land`): it
/// stretches as it rises and falls and is round at the top of the arc, leans into the hop and back as it comes
/// down, and squashes on landing (80 ms down to 0.88 high, then the `setDown` spring back with one small
/// overshoot). Scales are about the figure's base; the width keeps the volume. Plain maths so it is tested.
public enum PieceBounce {
    /// Landing squash depth on the last hop of a move, and on the hops in between (shorter, the piece goes on).
    public static let landDepth: Double = 0.12
    public static let passDepth: Double = 0.06
    /// Time down to the deepest squash (`Motion.land`).
    public static let squashTime: Double = 0.08
    /// The spring back (`Motion.setDown`: response 0.42 s, damping 0.74).
    public static let response: Double = 0.42
    public static let damping: Double = 0.74
    /// How long a landing takes to settle back to 1 (within 0.5%).
    public static let settleTime: Double = 0.65

    /// Height scale in the air at progress `u` (0...1) of a hop: 1 at take-off, the top and landing, up to 1.09
    /// on the way up and down.
    public static func stretch(progress u: Double) -> Double {
        let s = sin(2 * Double.pi * min(max(u, 0), 1))
        return 1 + 0.09 * s * s
    }

    /// Lean (radians, forward positive) at progress `u` of a hop: into the hop on the way up, back on the way down.
    public static func lean(progress u: Double) -> Double {
        0.1 * sin(2 * Double.pi * min(max(u, 0), 1))
    }

    /// Height scale `t` seconds after a landing of `depth`.
    public static func squash(since t: Double, depth: Double = landDepth) -> Double {
        guard t > 0 else { return 1 }
        if t < squashTime { return 1 - depth * sin(t / squashTime * Double.pi / 2) }
        let s = t - squashTime
        guard s < settleTime - squashTime else { return 1 }
        let w = 2 * Double.pi / response
        let wd = w * (1 - damping * damping).squareRoot()
        let decay = exp(-damping * w * s)
        return 1 - depth * decay * (cos(wd * s) + damping * w / wd * sin(wd * s))
    }

    /// Width scale that keeps the volume for a height scale `sy`.
    public static func width(forHeight sy: Double) -> Double { 1 / max(sy, 0.2).squareRoot() }
}
