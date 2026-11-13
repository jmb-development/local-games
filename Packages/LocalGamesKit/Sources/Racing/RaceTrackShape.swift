import Foundation
import RealtimeKit

/// The toy track's shape across the road, and what stands beside it (pure maths: platform independent and
/// unit-tested; `RaceTrackPieces` and `RaceTrackside` build the 3D from it, and `Race3DScene` draws karts on it).
///
/// Scale: the kitchen is built at about 6 scene units per centimetre (`RaceScenery.roomUnit`), so a kart (26
/// units) is a toy about 4 cm long, and the road (140 units) is a 23 cm wide strip of snap-together track.
///
/// Cross-section, from the centreline outward (units; `hw` = the road's half width, 70; the wall = `hw` + the
/// grass, 140; heights above the cloth):
///
///     |s| <= hw            road deck, a plastic slab 2.4 thick (about 4 mm) lying on the cloth
///     hw .. hw + 10        kerb lip: a 0.8 step up at the road's edge, then a sloped top; on the outside of a bend
///                          the lip rises (a banked edge) by up to 6 more at its outer edge
///     hw + 10              the slab's outer edge: a vertical side face down to the cloth, with a clip at each joint
///     hw + 10 .. wall      tablecloth (the slow run-off), crumbs and peas scattered on it
///     wall .. wall + 6     a toy guard rail 7 tall standing on the cloth (the physics' invisible wall is its inner
///                          face), with a clip post at every joint
///     beyond               spice-jar rows, stacked mugs and plates, the big counter-top landmarks
///
/// Nothing here changes the road the physics drives on: heights are drawing only.
public enum RaceTrackShape {
    // MARK: Cross-section

    /// Top of the road deck above the cloth.
    public static let deckTop: Double = 2.4
    /// Width of the kerb lip along each edge of the deck.
    public static let kerbWidth: Double = 10
    /// The lip's step above the deck.
    public static let lipHeight: Double = 0.8
    /// The most the outer lip rises on the tightest bends.
    public static let maxBerm: Double = 6
    /// A kart rolling off the slab's edge eases down to the cloth over this much ground.
    public static let stepRun: Double = 8
    /// The guard rail: its inner face stands on the physics' wall, this thick and this tall.
    public static let railThickness: Double = 6
    public static let railHeight: Double = 7

    /// Curvature (1/units) where the banked lip starts to rise, and where it is at its full height (a 220 radius).
    static let bermFrom = 1.0 / 900
    static let bermFull = 1.0 / 220

    /// The slab's outer edge from the centreline.
    public static func slabEdge(halfWidth hw: Double) -> Double { hw + kerbWidth }

    /// The guard rail's inner face from the centreline (the physics' invisible wall).
    public static func railInner(halfWidth hw: Double) -> Double { hw + RacePhysics.grassWidth }

    /// Per centreline point: how far the lip on the outside of the bend rises, signed by side (+ when the outside
    /// is the right of travel, - the left; 0 on a straight). Smoothed along the lap so it rises and falls gently.
    public static func berms(_ points: [Vec2]) -> [Double] {
        let n = points.count
        guard n >= 5 else { return Array(repeating: 0, count: n) }
        let k = TrackGenerator.curvatures(points)
        let raw = k.map { c -> Double in
            let t = min(max((abs(c) - bermFrom) / (bermFull - bermFrom), 0), 1)
            let h = t * t * (3 - 2 * t) * maxBerm
            // Positive curvature turns right (toward +lateral), so the outside is on the left.
            return c > 0 ? -h : h
        }
        let reach = 3
        return (0..<n).map { i in
            (-reach...reach).reduce(0) { $0 + raw[((i + $1) % n + n) % n] } / Double(2 * reach + 1)
        }
    }

    /// The lip's height above the cloth at its outer edge on side `side` (-1 left, +1 right) where the berm is
    /// `berm`.
    public static func lipTop(berm: Double, side: Double) -> Double {
        let outer = (berm > 0) == (side > 0) ? abs(berm) : 0
        return deckTop + lipHeight + outer
    }

    /// The height of whatever is under lateral offset `s` (positive = right of travel) where the berm is `berm`:
    /// the deck, the kerb lip, the step down off the slab, or the cloth (0). Hills come on top of this.
    public static func surfaceHeight(lateral s: Double, berm: Double, halfWidth hw: Double) -> Double {
        let a = abs(s)
        if a <= hw { return deckTop }
        let side: Double = s < 0 ? -1 : 1
        let top = lipTop(berm: berm, side: side)
        let edge = slabEdge(halfWidth: hw)
        if a <= edge {
            let lip = deckTop + lipHeight
            return lip + (top - lip) * (a - hw) / kerbWidth
        }
        if a >= edge + stepRun { return 0 }
        let t = (a - edge) / stepRun
        return top * (1 - t * t * (3 - 2 * t))
    }

    /// The sideways slope (rise per unit of lateral offset) of the surface at `s`, for tilting a kart on the lip.
    public static func surfaceSlope(lateral s: Double, berm: Double, halfWidth hw: Double) -> Double {
        let e = 1.0
        return (surfaceHeight(lateral: s + e, berm: berm, halfWidth: hw)
            - surfaceHeight(lateral: s - e, berm: berm, halfWidth: hw)) / (2 * e)
    }

    // MARK: The verge

    /// A crumb or a pea lying on the cloth between the slab and the rail.
    public struct VergeBit: Equatable, Sendable {
        public enum Kind: Int, Sendable { case crust, cookie, pea }
        public let kind: Kind
        public let position: Vec2
        /// Its size (a crumb's width, a pea's radius).
        public let size: Double
        /// A turn about the vertical (radians).
        public let turn: Double
        /// Centreline distance (for the height of a hill under it).
        public let distance: Double
        /// Which eighth of the lap it is in (bits are merged into one mesh per eighth, so far ones can be culled).
        public let chunk: Int
    }

    /// Chunks per lap for merged verge meshes.
    public static let vergeChunks = 8

    /// Crumbs and peas kicked onto the cloth either side of the slab, thickest near its edge, never on any part
    /// of the road or the rail, the same on every phone. `density` (0...1) thins them for lower graphics tiers.
    public static func verge(_ track: Track, seed: Int, density: Double) -> [VergeBit] {
        let length = track.length
        guard length > 0, density > 0 else { return [] }
        let hw = track.halfWidth
        let edge = slabEdge(halfWidth: hw), rail = railInner(halfWidth: hw)
        let span = rail - edge - 10
        guard span > 4 else { return [] }
        var rng = SceneryRandom(seed: UInt64(bitPattern: Int64(seed) &* 0x5851_F42D &+ 77))
        var out: [VergeBit] = []
        var d = 0.0
        let chance = 0.6 * min(max(density, 0), 1)
        while d < length {
            defer { d += 12 }
            let pose = track.pose(atDistance: d)
            let forward = Vec2(angle: pose.heading), right = forward.perpendicular
            for side in [-1.0, 1.0] {
                let roll = rng.next(), along = rng.next(), across = rng.next(), pick = rng.next(), size = rng.next()
                let turn = rng.next()
                guard roll < chance else { continue }
                // Biased toward the slab: most crumbs land just off its edge.
                let lateral = side * (edge + 4 + across * across * span)
                let p = pose.position + right * lateral + forward * ((along - 0.5) * 10)
                let near = track.closestPoint(to: p).distance
                guard near > edge + 3, near < rail - 5 else { continue }
                let kind: VergeBit.Kind = pick < 0.22 ? .pea : (pick < 0.6 ? .crust : .cookie)
                let bitSize = kind == .pea ? 2.4 + size * 0.8 : 2.4 + size * 3.2
                out.append(VergeBit(kind: kind, position: p, size: bitSize, turn: turn * 2 * .pi, distance: d,
                                    chunk: min(vergeChunks - 1, Int(d / length * Double(vergeChunks)))))
            }
        }
        return out
    }

    // MARK: Trackside

    /// A big thing standing just outside the rail: a row of spice jars along a straight, or stacked mugs or
    /// plates on the inside of a bend.
    public struct Trackside: Equatable, Sendable {
        public enum Kind: Int, Sendable { case spiceRow, mugStack, plateStack }
        public let kind: Kind
        /// Where it stands (a spice row's middle).
        public let position: Vec2
        /// The road's heading beside it (a spice row runs along it).
        public let heading: Double
        /// Which side of the road (-1 left, +1 right of travel).
        public let side: Int
        public let distance: Double
        /// Jars in a row (1 for stacks).
        public let count: Int
    }

    /// Spice jars in a row stand this far apart, this far outside the rail's inner face (their middles).
    public static let jarSpacing: Double = 22
    public static let jarOffset: Double = railThickness + 11
    /// A stack's middle stands this far outside the rail's inner face.
    public static let stackOffset: Double = 46
    /// A stack's or a jar's footprint radius.
    public static let jarRadius: Double = 9
    public static let stackRadius: Double = 30

    /// Spice rows along straights (about every 900 units, alternating sides) and stacks on the inside of the
    /// tightest bends, clear of the road, of another stretch of road, of the landmarks, the bridges, the start
    /// gantry, ramps and hills. Deterministic: the same on every phone.
    public static func trackside(_ course: RaceCourse, bridges: [Double], landmarks: [RaceScenery.Landmark],
                                 seed: Int) -> [Trackside] {
        let track = course.track
        let length = track.length
        guard length > 1200 else { return [] }
        let rail = railInner(halfWidth: track.halfWidth)
        let samples = track.centerline.sample(count: max(40, Int((length / 30).rounded())))
        let k = TrackGenerator.curvatures(samples)
        let ds = length / Double(samples.count)
        var rng = SceneryRandom(seed: UInt64(bitPattern: Int64(seed) &* 131 &+ 3))
        var out: [Trackside] = []

        func clearOfSetPieces(_ d: Double, reach: Double) -> Bool {
            let wrapped = { (x: Double) -> Double in let r = abs(x).truncatingRemainder(dividingBy: length); return min(r, length - r) }
            return wrapped(d) > 240 + reach
                && bridges.allSatisfy { wrapped($0 - d) > 300 + reach }
                && course.features.allSatisfy { wrapped($0.distance - d) > $0.halfSize.length + ($0.kind == .hill ? 200 : 60) + reach }
        }
        func clearOfLandmarks(_ p: Vec2, radius: Double) -> Bool {
            landmarks.allSatisfy { $0.position.distance(to: p) > RaceScenery.landmarkRadius + radius + 16 }
        }
        func clearOfRoad(_ p: Vec2, radius: Double) -> Bool {
            track.closestPoint(to: p).distance >= rail + railThickness + radius - 2
        }

        // Spice rows on straights.
        var side = rng.next() < 0.5 ? -1 : 1
        var d = 520.0
        while d < length - 300 {
            let i = min(samples.count - 1, Int(d / ds))
            let straight = (-4...4).allSatisfy { abs(k[((i + $0) % samples.count + samples.count) % samples.count]) < 1 / 700.0 }
            let count = 6 + Int(rng.next() * 3)
            let half = Double(count - 1) * jarSpacing / 2
            guard straight, clearOfSetPieces(d, reach: half) else { d += 140; continue }
            let pose = track.pose(atDistance: d)
            let forward = Vec2(angle: pose.heading), right = forward.perpendicular
            var placed = false
            for s in [side, -side] {
                let middle = pose.position + right * (Double(s) * (rail + jarOffset))
                let jars = (0..<count).map { middle + forward * (Double($0) * jarSpacing - half) }
                guard jars.allSatisfy({ clearOfRoad($0, radius: jarRadius) && clearOfLandmarks($0, radius: jarRadius) })
                else { continue }
                out.append(Trackside(kind: .spiceRow, position: middle, heading: pose.heading, side: s, distance: d,
                                     count: count))
                placed = true
                break
            }
            side = -side
            d += placed ? 900 + rng.next() * 200 : 140
        }

        // Stacks on the inside of the tightest bends, at the apex.
        var lastStack = -Double.infinity
        var stackKind = rng.next() < 0.5
        for i in samples.indices {
            let c = k[i]
            guard abs(c) > 1 / 360.0 else { continue }
            let n = samples.count
            // A local peak of the bend.
            guard abs(c) >= abs(k[(i + 1) % n]), abs(c) > abs(k[(i - 1 + n) % n]) else { continue }
            let dist = Double(i) * ds
            guard dist - lastStack > 600, clearOfSetPieces(dist, reach: stackRadius) else { continue }
            let pose = track.pose(atDistance: dist)
            let s = c > 0 ? 1 : -1   // turning right: the inside is on the right
            let p = pose.position + Vec2(angle: pose.heading).perpendicular * (Double(s) * (rail + stackOffset))
            guard clearOfRoad(p, radius: stackRadius), clearOfLandmarks(p, radius: stackRadius),
                  out.allSatisfy({ $0.position.distance(to: p) > 220 }) else { continue }
            out.append(Trackside(kind: stackKind ? .mugStack : .plateStack, position: p, heading: pose.heading, side: s,
                                 distance: dist, count: 1))
            stackKind.toggle()
            lastStack = dist
        }
        return out
    }
}
