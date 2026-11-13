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
    /// the middle, otherwise round a ring wide enough that bases don't overlap. Slot 0 (the player whose turn it
    /// is, when they share the space) stands nearest a camera at `cameraYaw` degrees (`BoardCameraPose.yaw`), so
    /// nobody stands in front of them and their name card in front of their feet covers no one; the rest go round.
    public static func seatOffset(slot: Int, of count: Int, cameraYaw: Double = 0) -> SIMD2<Double> {
        guard count > 1 else { return .zero }
        let radius = ringRadius(count)
        let toward = cameraYaw * Double.pi / 180
        // Toward the camera is (sin yaw, cos yaw) in (x, z): the angle pi/2 - yaw.
        let angle = Double.pi / 2 - toward + 2 * Double.pi * Double(slot % count) / Double(count)
        return SIMD2(cos(angle) * radius, sin(angle) * radius)
    }

    /// Radius of the ring `count` pieces stand on (chords between neighbours at least a base and a bit).
    public static func ringRadius(_ count: Int) -> Double {
        guard count > 1 else { return 0 }
        let chord = 2 * figureBaseRadius + 0.3
        return max(2.4, chord / (2 * sin(Double.pi / Double(count))))
    }

    /// Where a piece stands: the top of its tile plus its seat offset.
    public static func piecePosition(space: Int, slot: Int, of count: Int, cameraYaw: Double = 0) -> SIMD3<Double> {
        let o = seatOffset(slot: slot, of: count, cameraYaw: cameraYaw)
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

    /// The resting facing for a camera at `cameraYaw` degrees (`BoardCameraPose.yaw`): toward it.
    public static func restYaw(cameraYaw: Double) -> Double {
        let r = cameraYaw * Double.pi / 180
        return yaw(facing: SIMD2(sin(r), cos(r)))
    }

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
// What a player needs to see, phase by phase, and how the camera gives it to them. Worked out for two phones in
// portrait with the board's HUD (`BoardViewport`, measured in `BoardScreen`):
//
//   393 x 852 (iPhone 15/16):  top 254 (status bar, navigation bar, seat strip, status row, 8 air), bottom 118
//                              (Roll bar, home indicator, 8 air): free area 393 x 480 pt.
//   375 x 667 (iPhone SE):     top 205 (20 + 44 bars, same HUD, no Dynamic Island), bottom 84 (no home
//                              indicator): free area 375 x 378 pt.
//
// Vertical field of view 40 degrees: at camera distance d the screen is 0.73 d cm tall at the subject. A figurine
// is 6.9 cm tall and spaces are about 10 cm apart, so six spaces of path are about 60 cm, plus the mover's crowd.
//
// The free area is about as tall as it is wide, and the camera looks down at 44 to 55 degrees, so a run of path
// going up the screen is foreshortened by sin(elevation), about 0.7: the same free area holds about 1.5 times as
// much path running up it as across it. The loop has long sides (spaces 3 to 10 and 16 to 23 run up and down) and
// short ends (the bottom and top rows run across), so from most spaces the six ahead turn a corner.
//
// 1. The roll (and a fork) is a decision: the mover stands at the near end of the shot and the next six spaces
//    along every branch run away from them. `BoardCameraDirector.rollShot` tries yaws from -30 to +30 degrees
//    (5 degree steps) and keeps the one that shows the road largest. Measured with the six spaces ahead framed
//    and the mover alone: at yaw 0 the mover is readable (below) from 11 of the 30 spaces on the 393 x 852 phone
//    and 10 on the SE; with the yaw, from 18 and 16. Yaw 45 would add a few more (the top and bottom rows) but
//    would double the turn between two players' shots. So the yaw is held to +-30 degrees: a change of turn
//    turns the table by at most 60 degrees, inside the same 0.6 s glide. The symbols on the tiles stay upright
//    enough to read, name cards and fork labels are billboards, the light and the room were set for yaw 0 and
//    look the same this close to it, and the whole-board shot stays at yaw 0 so the board always reads the same
//    way when you step back.
// 2. Readable first: the mover must stand at least `BoardCamera.readableHeight` (30 pt, head to foot as drawn,
//    after the tilt) on screen. When six spaces ahead cannot be framed that large, the roll and fork shots frame
//    as many spaces ahead as can (5, 4, ... down to 1, along every branch) and the next space on each branch
//    that is off screen gets a cue on the edge of the free area, pointing along the path (`aheadCueSpaces`).
//    The approach to the Sugar Bowl fork (spaces 14 to 18 see both the shortcut and the long way), the
//    approach to the bridge fork and the corners after the long sides use this: 12 spaces on the 393 x 852 phone
//    (five ahead from most, three from 16 to 18), 14 on the SE (two from 17 and 18). Every one of them is
//    checked in `PartyBoardCameraCompositionTests`: one more step would make the mover too small at every yaw.
// 3. The yaw chosen at the roll (or the fork) holds for the whole turn: the move and the landing are framed at
//    the same yaw, so the table never turns while a piece hops. A move is one still shot holding every space it
//    will pass, the arcs and the die, when that keeps the mover readable; otherwise it pushes in as it goes, each
//    window holding the hop in flight and every space still to come (`moveWindows`), on the hop's own clock.
// 4. Between shots the camera glides (`BoardCameraGlide`): 0.3 to 0.6 s, eased out, and pulled back in the
//    middle just enough that the new subject is inside the free area from 40% of the glide on (a cross-board
//    change of mover swoops out to most of the board and back). A stiff spring (`BoardCameraSpring`, omega 20)
//    smooths the hand-overs and the pinch: a new mover's shot has settled within 0.7 s.
// 5. Pieces sharing a space stand round a ring with the mover nearest the camera, and the mover's name card
//    stands on the table in front of their feet (`BoardShot.nameplate`), so it never covers anyone's head.
// 6. The player can look around on purpose: pinch to zoom (to the whole board), drag to pan (`dragged`), and
//    the whole-board button. Their own decision (the roll, a fork) and a new turn snap back to the composed shot.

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
    /// HUD pieces floating inside the free area: nothing is framed under them.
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

/// A tabletop camera: it looks at `target` from `distance` away, `elevation` degrees above the table, with a
/// vertical field of view of `fov` degrees. At `yaw` 0 it stands on the +z side (the Napkin start's edge) looking
/// toward -z; a positive yaw (degrees) swings it round toward +x, turning the table clockwise on screen.
public struct BoardCameraPose: Hashable, Sendable {
    public var target: SIMD3<Double>
    public var distance: Double
    public var elevation: Double
    public var fov: Double
    public var yaw: Double

    public init(target: SIMD3<Double>, distance: Double, elevation: Double, fov: Double = BoardCamera.fov, yaw: Double = 0) {
        self.target = target
        self.distance = distance
        self.elevation = elevation
        self.fov = fov
        self.yaw = yaw
    }

    private var radians: Double { elevation * Double.pi / 180 }
    private var yawRadians: Double { yaw * Double.pi / 180 }
    /// From the target toward the eye (unit).
    public var back: SIMD3<Double> {
        SIMD3(sin(yawRadians) * cos(radians), sin(radians), cos(yawRadians) * cos(radians))
    }
    public var eye: SIMD3<Double> { target + back * distance }
    public var forward: SIMD3<Double> { -back }
    /// Screen right, along the table.
    public var right: SIMD3<Double> { SIMD3(cos(yawRadians), 0, -sin(yawRadians)) }
    public var up: SIMD3<Double> { SIMD3(-sin(radians) * sin(yawRadians), cos(radians), -sin(radians) * cos(yawRadians)) }
    /// Along the table away from the camera (up the screen), as (x, z).
    public var away: SIMD2<Double> { SIMD2(-sin(yawRadians), -cos(yawRadians)) }

    /// `p` in normalised device coordinates for `viewport` (nil when behind the camera).
    public func project(_ p: SIMD3<Double>, in viewport: BoardViewport) -> SIMD2<Double>? {
        let v = p - eye
        let depth = (v * forward).sum()
        guard depth > 0.1 else { return nil }
        let t = tan(fov * Double.pi / 360)
        return SIMD2((v * right).sum() / (depth * t * viewport.aspect), (v * up).sum() / (depth * t))
    }

    /// Straight-line blend of two poses (`t` 0 = `a`, 1 = `b`), the yaw the short way round.
    public static func blend(_ a: BoardCameraPose, _ b: BoardCameraPose, _ t: Double) -> BoardCameraPose {
        let u = min(max(t, 0), 1)
        return BoardCameraPose(target: a.target + (b.target - a.target) * u,
                               distance: a.distance + (b.distance - a.distance) * u,
                               elevation: a.elevation + (b.elevation - a.elevation) * u,
                               fov: a.fov + (b.fov - a.fov) * u,
                               yaw: a.yaw + BoardCamera.turn(from: a.yaw, to: b.yaw) * u)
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
    /// The farthest the automatic camera turns from the whole board's yaw 0 (degrees; see the notes above).
    public static let yawLimit: Double = 30
    /// The yaws a decision shot tries, nearest 0 first (so a tie keeps the table square).
    public static let yawCandidates: [Double] = [0] + stride(from: 5.0, through: yawLimit, by: 5).flatMap { [$0, -$0] }

    /// The mover must stand at least this tall on screen (points, head to foot as drawn) in the roll, fork and
    /// still move shots.
    public static let readableHeight: Double = 30

    /// How tall (points, head to foot as drawn) a figure standing at `foot` is in `pose`.
    public static func figureHeight(at foot: SIMD3<Double>, _ pose: BoardCameraPose, in viewport: BoardViewport) -> Double {
        guard let a = pose.project(foot, in: viewport),
              let b = pose.project(foot + SIMD3(0, BoardLayout3D.figureHeight, 0), in: viewport) else { return 0 }
        return (b.y - a.y) / 2 * viewport.height
    }

    /// The shortest turn (degrees, -180...180) from yaw `a` to yaw `b`.
    public static func turn(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    /// The close shot of `subject`, moved so the subject sits in the middle of the free area.
    public static func follow(_ subject: SIMD3<Double>, in viewport: BoardViewport,
                              distance: Double = followDistance, elevation: Double = followElevation) -> BoardCameraPose {
        let pose = BoardCameraPose(target: subject, distance: distance, elevation: elevation)
        return centred(pose, points: [subject], in: viewport)
    }

    /// The shot that shows every one of `points` inside the free area (with `margin`), as close as it can, at yaw 0.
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

    /// The closest shot at `yaw` (never nearer than `closest`) that shows every one of `points` inside the free
    /// area with `margin`, clear of the blocked HUD pieces, with the points' extent centred in it. Its elevation
    /// follows `elevation(forDistance:)`.
    public static func framing(_ points: [SIMD3<Double>], in viewport: BoardViewport, overview: BoardCameraPose,
                               yaw: Double = 0, closest: Double = followDistance,
                               margin: Double = shotMargin) -> BoardCameraPose {
        guard !points.isEmpty else { return overview }
        var elevation = followElevation
        var pose = tightest(points, elevation: elevation, yaw: yaw, in: viewport, closest: closest, margin: margin)
        for _ in 0..<4 {
            let e = self.elevation(forDistance: pose.distance, overview: overview)
            if abs(e - elevation) < 0.02 { break }
            elevation = e
            pose = tightest(points, elevation: elevation, yaw: yaw, in: viewport, closest: closest, margin: margin)
        }
        // A HUD piece floating inside the free area: step back until nothing is under it.
        var tries = 0
        while !viewport.blocked.isEmpty && !fits(points, pose, in: viewport, margin: margin) && tries < 40 {
            pose = tightest(points, elevation: elevation, yaw: yaw, in: viewport, closest: pose.distance * 1.06, margin: margin)
            tries += 1
        }
        return pose
    }

    /// The tightest pose at a fixed angle: each edge of the free area (shrunk by `margin`) is a plane through the
    /// eye, so "every point inside" is a set of linear limits on the eye's position. Along the view the eye goes
    /// as far in as both the horizontal and the vertical pair allow; across it, it sits in the middle of the
    /// room left. Exact, and no search.
    static func tightest(_ points: [SIMD3<Double>], elevation: Double, yaw: Double, in viewport: BoardViewport,
                         closest: Double, margin: Double) -> BoardCameraPose {
        let axes = BoardCameraPose(target: .zero, distance: 1, elevation: elevation, yaw: yaw)
        let r = axes.right, u = axes.up, f = axes.forward
        let t = tan(fov * Double.pi / 360)
        let region = viewport.region
        let mx = (region.maxX - region.minX) / 2 * margin, my = (region.maxY - region.minY) / 2 * margin
        let x0 = (region.minX + mx) * t * viewport.aspect, x1 = (region.maxX - mx) * t * viewport.aspect
        let y0 = (region.minY + my) * t, y1 = (region.maxY - my) * t
        // A point p is inside when x0 <= (p.r - e.r) / (p.f - e.f) <= x1 (and the same with u, y0, y1).
        var a = -Double.infinity, b = Double.infinity, c = -Double.infinity, d = Double.infinity
        for p in points {
            let pr = (p * r).sum(), pu = (p * u).sum(), pf = (p * f).sum()
            a = max(a, pr - x1 * pf)
            b = min(b, pr - x0 * pf)
            c = max(c, pu - y1 * pf)
            d = min(d, pu - y0 * pf)
        }
        var ef = min((b - a) / max(x1 - x0, 1e-9), (d - c) / max(y1 - y0, 1e-9))
        func eye(_ ef: Double) -> SIMD3<Double> {
            let er = (a + x1 * ef + b + x0 * ef) / 2, eu = (c + y1 * ef + d + y0 * ef) / 2
            return r * er + u * eu + f * ef
        }
        // The pose looks at the table top (tile height), `distance` back from it.
        let floor = BoardLayout3D.matTop + 0.9
        let sine = sin(elevation * Double.pi / 180)
        var e = eye(ef)
        var distance = (e.y - floor) / sine
        if distance < closest {
            // Stepping back along the view moves the target point by nothing and the distance by the same amount.
            ef -= closest - distance
            e = eye(ef)
            distance = closest
        }
        return BoardCameraPose(target: e + f * distance, distance: distance, elevation: elevation, yaw: yaw)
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
        // Slide along the screen's own axes on the table: right moves the picture across, away moves it up.
        let right = p.right, away = SIMD3(p.away.x, 0, p.away.y)
        let h = max(0.5, p.distance * 0.01)
        for _ in 0..<8 {
            guard let c = centreOf(p) else { return p }
            let error = c - goal
            if abs(error.x) < 1e-6 && abs(error.y) < 1e-6 { break }
            var px = p, pz = p
            px.target += right * h
            pz.target += away * h
            guard let cx = centreOf(px), let cz = centreOf(pz) else { return p }
            let dx = (cx.x - c.x) / h, dz = (cz.y - c.y) / h
            if abs(dx) > 1e-9 { p.target -= right * (error.x / dx) }
            if abs(dz) > 1e-9 { p.target -= away * (error.y / dz) }
        }
        return p
    }
}

/// The points each kind of shot must keep on screen (scene centimetres). Plain maths, tested off the phone.
public enum BoardShot {
    /// Above a piece's tile: the figure, then the die floating and bouncing over its head while it moves.
    public static let dieTop: Double = 7.6
    /// The mover's name card at the roll: it stands on the table `ahead` cm in front of their feet (toward the
    /// camera), its middle `height` cm over the tile top; half width and half height. In front of the mover and
    /// below their feet on screen, it covers nobody: whoever shares the space stands behind or beside them.
    public static let nameplate: (ahead: Double, height: Double, halfWidth: Double, halfHeight: Double) = (5.4, 1.9, 5.4, 1.8)
    /// A fork option's floating label: height over the tile, half width and half height.
    public static let label: (lift: Double, halfWidth: Double, halfHeight: Double) = (6.5, 8, 1.6)
    /// Spaces of the road ahead shown at the roll: a full die roll (fewer if that would make the mover too small).
    public static let rollAhead = 6
    /// Spaces past each fork option shown at a fork (fewer if that would make the mover too small).
    public static let forkAhead = 5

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

    /// The spaces exactly `step` steps on from `from` along every branch (the first ones a shot that frames
    /// `step - 1` ahead leaves out).
    public static func ring(of from: Int, step: Int) -> [Int] {
        let inner = Set(ahead(of: from, steps: step - 1))
        return ahead(of: from, steps: step).filter { !inner.contains($0) && $0 != from }
    }

    /// The middle of the mover's name card when the mover stands at `foot` and the camera is at `yaw`.
    public static func nameplateCentre(foot: SIMD3<Double>, yaw: Double) -> SIMD3<Double> {
        let r = yaw * Double.pi / 180
        let n = nameplate
        return foot + SIMD3(sin(r) * n.ahead, n.height, cos(r) * n.ahead)
    }

    /// The name card's corners (it faces the camera, so it spans the camera's right and roughly its up).
    public static func nameplateCorners(foot: SIMD3<Double>, yaw: Double) -> [SIMD3<Double>] {
        let c = nameplateCentre(foot: foot, yaw: yaw)
        let r = yaw * Double.pi / 180
        let side = SIMD3(cos(r), 0, -sin(r)) * nameplate.halfWidth
        let up = SIMD3<Double>(0, nameplate.halfHeight, 0)
        let near = SIMD3(sin(r), 0, cos(r)) * nameplate.halfHeight
        return [c - side + up, c + side + up, c - side - up + near, c + side - up + near]
    }

    /// The roll: the mover (with the `sharing` - 1 others on their space round them) and the name card in front
    /// of them, and the road ahead (`steps` spaces along every branch). `yaw` places the crowd and the card.
    public static func roll(mover: Int, ahead steps: Int = rollAhead, yaw: Double = 0, sharing: Int = 1) -> [SIMD3<Double>] {
        let foot = BoardLayout3D.position(of: mover)
        let ring = BoardLayout3D.ringRadius(sharing)
        let tile = TileStyle.of(Board.space(mover)).radius + 0.6
        var points = column(foot, radius: max(tile, ring + BoardLayout3D.figureBaseRadius), height: BoardLayout3D.figureHeight + 1)
        // The mover stands at the front of a crowd: their card stands a ring radius further forward.
        let r = yaw * Double.pi / 180
        points += nameplateCorners(foot: foot + SIMD3(sin(r), 0, cos(r)) * ring, yaw: yaw)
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
        for hop in 0..<(path.count - 1) { points += hopArc(path: path, hop: hop) }
        return points
    }

    /// The piece in flight on hop `hop` of `path` (0 = the first), sampled at its start, top and end, with the
    /// die over its head.
    public static func hopArc(path: [Int], hop: Int) -> [SIMD3<Double>] {
        guard hop >= 0, hop + 1 < path.count else { return [] }
        let top = BoardLayout3D.figureHeight + dieTop
        let pa = BoardLayout3D.position(of: path[hop]), pb = BoardLayout3D.position(of: path[hop + 1])
        return [0, 0.25, 0.5, 0.75, 1].flatMap { t in
            column(BoardLayout3D.hop(from: pa, to: pb, t: t), radius: BoardLayout3D.figureBaseRadius + 0.3, height: top)
        }
    }

    /// One window of a move that pushes in as it goes, once `landed` hops are done: the hop just finished and the
    /// one in flight (piece and die), every space still to come and the landing with room for a crowd.
    public static func moveWindow(path: [Int], landed: Int) -> [SIMD3<Double>] {
        guard let last = path.last else { return [] }
        let top = BoardLayout3D.figureHeight + dieTop
        var points = space(last, crowd: true, headroom: top)
        let i = min(max(landed, 0), path.count - 1)
        for id in path[i...].dropLast() { points += space(id) }
        points += hopArc(path: path, hop: i - 1) + hopArc(path: path, hop: i)
        return points
    }

    /// A fork: the fork's tile with the piece on it, both options with their labels, and the road past each.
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

/// A decision shot (the roll, a fork): the pose, and how many spaces ahead it frames along every branch.
public struct BoardDecisionShot: Hashable, Sendable {
    public var pose: BoardCameraPose
    public var ahead: Int

    public init(pose: BoardCameraPose, ahead: Int) {
        self.pose = pose
        self.ahead = ahead
    }
}

/// What the camera shows, phase by phase (see the notes at the top of this section).
public enum BoardCameraDirector {
    /// The automatic shot for a phase: the whole board when there is nothing in particular to frame (a standoff,
    /// between rounds). The roll and a fork choose their own yaw; the move and the landing keep the turn's `yaw`
    /// (nil: the roll's from where the path starts). A move too long to frame with a readable mover returns the
    /// first window of its push-in here (`moveWindows`, `panned`).
    public static func shot(phase: PartyBoard.Phase, moverSpace: Int?, path: [Int], forkFrom: Int?, forkOptions: [Int]?,
                            yaw: Double? = nil, sharing: Int = 1, overview: BoardCameraPose,
                            in viewport: BoardViewport) -> BoardCameraPose {
        guard let mover = moverSpace else { return overview }
        var turnYaw: Double { yaw ?? rollShot(mover: path.first ?? mover, overview: overview, in: viewport).pose.yaw }
        switch phase {
        case .roll:
            return rollShot(mover: mover, sharing: sharing, overview: overview, in: viewport).pose
        case .moving:
            let y = turnYaw
            guard path.count > 1 else {
                return BoardCamera.framing(BoardShot.event(mover: mover, path: []), in: viewport, overview: overview, yaw: y)
            }
            return moveShot(path: path, yaw: y, overview: overview, in: viewport)
                ?? moveWindows(path: path, yaw: y, overview: overview, in: viewport).first ?? overview
        case .fork:
            return forkShot(from: forkFrom ?? mover, options: forkOptions ?? [], overview: overview, in: viewport).pose
        case .event:
            return BoardCamera.framing(BoardShot.event(mover: mover, path: path), in: viewport, overview: overview, yaw: turnYaw)
        default:
            return overview
        }
    }

    /// The best of the yaw candidates for a set of points (`points(yaw)`): the one that draws the figure at
    /// `foot` largest, a little in favour of a square table; only readable ones count when any is. Nil when
    /// `readableOnly` and none is.
    static func bestYaw(foot: SIMD3<Double>, overview: BoardCameraPose, in viewport: BoardViewport, readableOnly: Bool,
                        points: (Double) -> [SIMD3<Double>]) -> BoardCameraPose? {
        var best: BoardCameraPose?
        var bestScore = -Double.infinity
        for yaw in BoardCamera.yawCandidates {
            let pose = BoardCamera.framing(points(yaw), in: viewport, overview: overview, yaw: yaw)
            let height = BoardCamera.figureHeight(at: foot, pose, in: viewport)
            if readableOnly && height < BoardCamera.readableHeight { continue }
            let score = height * (1 - 0.08 * abs(yaw) / BoardCamera.yawLimit)
            if score > bestScore + 1e-9 {
                bestScore = score
                best = pose
            }
        }
        return best
    }

    /// The roll: the mover at the near end of the shot and the road ahead along every branch, as many spaces as
    /// keep the mover `BoardCamera.readableHeight` tall (six, a full die roll, from most spaces), at the best yaw.
    /// `sharing` counts the pieces on the mover's space, the mover included. (If even one space ahead could not
    /// be readable, the best shot of one space ahead.)
    public static func rollShot(mover: Int, sharing: Int = 1, overview: BoardCameraPose,
                                in viewport: BoardViewport) -> BoardDecisionShot {
        let foot = BoardLayout3D.position(of: mover)
        for steps in stride(from: BoardShot.rollAhead, through: 1, by: -1) {
            if let pose = bestYaw(foot: foot, overview: overview, in: viewport, readableOnly: true, points: {
                BoardShot.roll(mover: mover, ahead: steps, yaw: $0, sharing: sharing)
            }) {
                return BoardDecisionShot(pose: pose, ahead: steps)
            }
        }
        let pose = bestYaw(foot: foot, overview: overview, in: viewport, readableOnly: false) {
            BoardShot.roll(mover: mover, ahead: 1, yaw: $0, sharing: sharing)
        }
        return BoardDecisionShot(pose: pose ?? overview, ahead: 1)
    }

    /// A fork: the piece, both options with their labels and as much of each branch as keeps the piece readable.
    /// `ahead` counts the option itself.
    public static func forkShot(from: Int, options: [Int], overview: BoardCameraPose, in viewport: BoardViewport) -> BoardDecisionShot {
        let foot = BoardLayout3D.position(of: from)
        for steps in stride(from: BoardShot.forkAhead, through: 0, by: -1) {
            if let pose = bestYaw(foot: foot, overview: overview, in: viewport, readableOnly: true, points: { _ in
                BoardShot.fork(from: from, options: options, ahead: steps)
            }) {
                return BoardDecisionShot(pose: pose, ahead: steps + 1)
            }
        }
        let pose = bestYaw(foot: foot, overview: overview, in: viewport, readableOnly: false) { _ in
            BoardShot.fork(from: from, options: options, ahead: 0)
        }
        return BoardDecisionShot(pose: pose ?? overview, ahead: 1)
    }

    /// Spaces the decision shot left out that deserve a cue on the edge of the free area: the next one along each
    /// branch past the `ahead` it framed (none when it framed a full die roll).
    public static func aheadCueSpaces(from: Int, ahead: Int) -> [Int] {
        guard ahead < BoardShot.rollAhead else { return [] }
        return BoardShot.ring(of: from, step: ahead + 1)
    }

    /// The one still shot of a whole move at `yaw`, or nil when it would draw the mover smaller than readable.
    public static func moveShot(path: [Int], yaw: Double = 0, overview: BoardCameraPose,
                                in viewport: BoardViewport) -> BoardCameraPose? {
        guard let first = path.first else { return nil }
        let pose = BoardCamera.framing(BoardShot.move(path: path), in: viewport, overview: overview, yaw: yaw)
        return BoardCamera.figureHeight(at: BoardLayout3D.position(of: first), pose, in: viewport) >= BoardCamera.readableHeight
            ? pose : nil
    }

    /// For a long move: one shot per space reached (index i once i hops have landed), each holding the hop in
    /// flight and everything still to come (`BoardShot.moveWindow`). The first holds the whole move; they push in
    /// as it goes, so no space the piece has yet to pass ever leaves the screen.
    public static func moveWindows(path: [Int], yaw: Double = 0, overview: BoardCameraPose,
                                   in viewport: BoardViewport) -> [BoardCameraPose] {
        guard path.count > 1 else { return [] }
        return path.indices.map { i in
            BoardCamera.framing(BoardShot.moveWindow(path: path, landed: i), in: viewport, overview: overview, yaw: yaw)
        }
    }

    /// The pushing-in shot `progress` (0...1) through the hop after `landed` hops: eased from one window to the next.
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

    /// How far (x, z, cm) the player has slid the table: `start` plus a drag of `translation` points (screen axes,
    /// y down), seen through `pose`. The table follows the finger at the depth of the shot's target, and the
    /// shot's target never leaves the placemat.
    public static func dragged(from start: SIMD2<Double>, translation: SIMD2<Double>, pose: BoardCameraPose,
                               in viewport: BoardViewport) -> SIMD2<Double> {
        let cmPerPoint = 2 * pose.distance * tan(pose.fov * Double.pi / 360) / viewport.height
        let sine = max(sin(pose.elevation * Double.pi / 180), 0.3)
        let right = SIMD2(pose.right.x, pose.right.z)
        // Finger right: the table goes right, so the camera looks further left; finger down: it looks further away.
        let raw = start - right * (translation.x * cmPerPoint) + pose.away * (translation.y * cmPerPoint / sine)
        return clampedPan(raw, for: pose)
    }

    /// `offset` limited so that `pose`'s target plus it stays over the placemat.
    public static func clampedPan(_ offset: SIMD2<Double>, for pose: BoardCameraPose) -> SIMD2<Double> {
        let hx = BoardLayout3D.matHalf.x, hz = BoardLayout3D.matHalf.z
        let x = min(max(pose.target.x + offset.x, -hx), hx), z = min(max(pose.target.z + offset.y, -hz), hz)
        return SIMD2(x - pose.target.x, z - pose.target.z)
    }

    /// `pose` with the player's slide applied (kept over the placemat).
    public static func pose(_ pose: BoardCameraPose, panned offset: SIMD2<Double>) -> BoardCameraPose {
        let o = clampedPan(offset, for: pose)
        var p = pose
        p.target += SIMD3(o.x, 0, o.y)
        return p
    }
}

/// A glide from the shot on screen to a new one: eased out over `duration` (0.3 to 0.6 s, longer for a bigger
/// change), and pulled back by up to `lift` cm in the middle when the new subject would otherwise sit outside the
/// free area for part of it. Plain maths, sampled every frame by the board and checked in the tests.
public struct BoardCameraGlide: Hashable, Sendable {
    public var from: BoardCameraPose
    public var start: Double
    public var duration: Double
    public var lift: Double

    /// From this far through the glide on, the new subject is inside the free area (with the smoothing spring
    /// behind it: the glide itself has it in by 0.25).
    public static let subjectInBy: Double = 0.4
    static let subjectInByAlone: Double = 0.25

    public init(from: BoardCameraPose, start: Double, duration: Double, lift: Double = 0) {
        self.from = from
        self.start = start
        self.duration = max(duration, 0.01)
        self.lift = lift
    }

    public var end: Double { start + duration }

    /// The glide from `from` to `goal` starting at `start`, sized so that `subject` (the new mover, say) is inside
    /// the free area from `subjectInBy` of the way on.
    public static func make(from: BoardCameraPose, to goal: BoardCameraPose, subject: [SIMD3<Double>], start: Double,
                            in viewport: BoardViewport) -> BoardCameraGlide {
        let move = from.target - goal.target
        let across = (move * move).sum().squareRoot() / max(min(from.distance, goal.distance), 1)
        let change = max(across, abs(from.distance - goal.distance) / max(goal.distance, 1),
                         abs(BoardCamera.turn(from: from.yaw, to: goal.yaw)) / 60)
        var glide = BoardCameraGlide(from: from, start: start, duration: 0.3 + 0.3 * min(change, 1))
        guard !subject.isEmpty else { return glide }
        func holds(_ lift: Double) -> Bool {
            var g = glide
            g.lift = lift
            for k in 0...20 {
                let u = subjectInByAlone + (1 - subjectInByAlone) * Double(k) / 20
                // (A little inside the edge: the smoothing spring trails the glide by a few points.)
                if !BoardCamera.fits(subject, g.pose(at: start + u * g.duration, toward: goal), in: viewport, margin: 0.04) {
                    return false
                }
            }
            return true
        }
        guard !holds(0) else { return glide }
        var lo = 0.0, hi = max(goal.distance, from.distance) * 2
        guard holds(hi) else { return glide }
        for _ in 0..<14 {
            let mid = (lo + hi) / 2
            if holds(mid) { hi = mid } else { lo = mid }
        }
        glide.lift = hi
        return glide
    }

    /// How far through (0...1, eased out: quick to leave, gentle to arrive) at `time`.
    public func progress(at time: Double) -> Double {
        let u = min(max((time - start) / duration, 0), 1)
        let v = 1 - u
        return 1 - v * v * v
    }

    /// The pose at `time`, gliding toward `goal` (which may itself move, as a push-in does).
    public func pose(at time: Double, toward goal: BoardCameraPose) -> BoardCameraPose {
        let f = progress(at: time)
        var p = BoardCameraPose.blend(from, goal, f)
        p.distance += lift * sin(Double.pi * f)
        return p
    }
}

/// The shown camera pose easing toward the wanted one: an exact critically damped spring per parameter (target,
/// distance, elevation, yaw), so it never overshoots and is the same at any frame rate. The big moves are glides
/// (`BoardCameraGlide`); the spring only smooths hand-overs and the pinch.
public struct BoardCameraSpring: Sendable {
    /// About a quarter of a second to settle.
    public static let omega: Double = 20

    public private(set) var pose: BoardCameraPose?
    private var targetVelocity = SIMD3<Double>.zero
    private var distanceVelocity: Double = 0
    private var elevationVelocity: Double = 0
    private var yawVelocity: Double = 0

    public init() {}

    /// Jumps straight to `pose`, at rest.
    public mutating func reset(to pose: BoardCameraPose?) {
        self.pose = pose
        targetVelocity = .zero
        distanceVelocity = 0
        elevationVelocity = 0
        yawVelocity = 0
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
        // The yaw the short way round: spring toward the goal unwrapped next to the shown yaw.
        advance(&p.yaw, &yawVelocity, p.yaw + BoardCamera.turn(from: p.yaw, to: goal.yaw))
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
