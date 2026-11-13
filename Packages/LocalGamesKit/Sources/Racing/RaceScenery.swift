import Foundation
import AppUI
import RealtimeKit

/// Where the race world's scenery goes: the kitchen room round the circuit, the big counter-top landmarks beside
/// the road, and the bridges over it. Pure layout maths (platform independent and unit-tested); the 3D view builds
/// the entities from it (`RaceWorld3D`, `RaceKitchen`). Everything is derived from the circuit alone, so every
/// phone dresses the same circuit the same way, and nothing here touches the road, the physics or the wire.
public enum RaceScenery {
    // MARK: The room

    /// Scene units per centimetre of the room's furniture: a kart (26 units) is a toy about 4 cm long, so the
    /// kitchen round it is a giant's kitchen (its wall cabinets are about 4.5 m up from the road's point of view).
    public static let roomUnit: Float = 6
    /// Scene units per centimetre of the big landmarks beside the road: a cereal box stands about five karts tall.
    public static let landmarkUnit: Float = 4.5
    /// How far the scenery reaches from the centreline: the tablecloth covers at least this much round the road.
    /// The scattered theme props stand up to the rail + 280 (`Race3DScene.addProps`), plus the largest prop's
    /// radius (30) and a margin (60); 515 leaves 5 to spare.
    public static let clothReach: Double = RaceTracks.halfWidth + RacePhysics.grassWidth + 25 + 260 + 30 + 60
    /// Bare worktop between the cloth's edge and the wall props.
    public static let counterMargin: Double = 120
    /// The ring of haze stays at least this far outside the furthest kerb.
    public static let hazeClearance: Double = 200

    /// The room's footprint for a circuit.
    public struct RoomPlan: Equatable, Sendable {
        /// The middle of the circuit's bounding box (the cloth, room, haze and dome are centred here).
        public let centre: Vec2
        /// Half the tablecloth's size (x, y in the 2D world).
        public let clothHalf: Vec2
        /// Half the room's play area (`KitchenRoom.build(around:)`): the cloth plus a strip of bare worktop.
        public let roomHalf: Vec2
        /// Gap from `roomHalf` to each wall (as `KitchenRoomPlan.wallGap` picks it).
        public let wallGap: Double
        /// The haze ring's radius round `centre`.
        public let hazeRadius: Double
        /// The furthest any part of the road (kerbs and grass included) reaches from `centre`.
        public let trackRadius: Double

        /// Distance from `centre` to the nearest wall.
        public var nearestWall: Double { min(roomHalf.x, roomHalf.y) + wallGap }
        /// Distance from `centre` to the room's far corners.
        public var cornerDistance: Double { (roomHalf + Vec2(wallGap, wallGap)).length }
        /// The room's wall height in scene units.
        public var wallHeight: Double { Double(KitchenRoomPlan.Size.wallHeight * RaceScenery.roomUnit) }
        /// A radius for the backdrop dome: just outside the room's corners, so a camera anywhere on the circuit
        /// never has its far side beyond the far plane (which showed as holes in the backdrop).
        public var domeRadius: Double { cornerDistance + 400 }
    }

    /// The room for `track`: a cloth covering the road and all its scenery, worktop round it, walls beyond, and a
    /// ring of haze between the circuit and the walls (inside the nearest walls whenever the circuit allows).
    public static func roomPlan(for track: Track) -> RoomPlan {
        let bounds = track.bounds ?? AABB(min: Vec2(-500, -500), max: Vec2(500, 500))
        let centre = (bounds.min + bounds.max) * 0.5
        // `bounds` already includes the road's half width; the scenery reaches further out.
        let spread = clothReach - track.halfWidth
        let clothHalf = Vec2(bounds.width / 2 + spread, bounds.height / 2 + spread)
        let roomHalf = clothHalf + Vec2(counterMargin, counterMargin)
        let gap = Double(KitchenRoomPlan.wallGap(requested: nil, halfExtent: SIMD2<Float>(Float(roomHalf.x), Float(roomHalf.y)),
                                                 unit: roomUnit))
        let edge = track.halfWidth + RacePhysics.grassWidth
        let trackRadius = track.centerline.points.reduce(0) { max($0, $1.distance(to: centre)) } + edge
        let nearestWall = min(roomHalf.x, roomHalf.y) + gap
        let haze = max(trackRadius + hazeClearance, nearestWall - 80)
        return RoomPlan(centre: centre, clothHalf: clothHalf, roomHalf: roomHalf, wallGap: gap, hazeRadius: haze,
                        trackRadius: trackRadius)
    }

    // MARK: Toy track

    /// Toy track pieces are about this long (world units)...
    public static let trackPiece: Double = 110

    /// ...exactly this long on a lap of `length`: a whole number of pieces, so the seams line up across the start.
    public static func pieceLength(lapLength length: Double) -> Double {
        guard length > 0, length.isFinite else { return trackPiece }
        return length / max(1, (length / trackPiece).rounded())
    }

    // MARK: Bridges

    /// Where the bridges over the road stand (centreline distances): one or two, on straight road away from
    /// ramps and hills and from each other, about 38% and 88% of the way round. The same on every phone.
    public static func bridgeDistances(_ course: RaceCourse) -> [Double] {
        let track = course.track
        let length = track.length
        guard length > 2400 else { return [] }
        let bend = RaceCourse.bendiness(track)
        let ds = length / Double(bend.count)
        var placed: [Double] = []
        for target in [0.38, 0.88] {
            var best: (d: Double, k: Double)?
            for i in bend.indices {
                let d = Double(i) * ds
                guard abs(d - target * length) < 0.15 * length, d > 600, d < length - 400, bend[i] < 1 / 500.0,
                      course.features.allSatisfy({ abs($0.distance - d) > ($0.kind == .hill ? 520 : 420) }),
                      placed.allSatisfy({ abs($0 - d) > 900 }) else { continue }
                let k = bend[i] + abs(d - target * length) * 1e-6
                if k < best?.k ?? .infinity { best = (d, k) }
            }
            guard let d = best?.d else { continue }
            placed.append(d)
        }
        return placed
    }

    // MARK: Landmarks

    /// A big counter-top thing standing close beside the road, for scale and a sense of speed.
    public struct Landmark: Equatable, Sendable {
        /// What it is (`RaceKitchen` turns the index into a cereal box, a kettle, stacked mugs...).
        public let pick: Int
        /// Where it stands (2D world).
        public let position: Vec2
        /// The turn (radians about +Y in 3D) that faces its front (+Z) toward the road.
        public let facing: Double
        /// Which side of the road (-1 left, +1 right of travel).
        public let side: Int
        /// The centreline distance it stands beside.
        public let distance: Double
    }

    /// How many kinds of landmark there are.
    public static let landmarkKinds = 7
    /// Spacing along the road between landmarks (about two seconds apart at full speed).
    public static let landmarkSpacing: Double = 460
    /// A landmark's footprint radius (the largest of them at `landmarkUnit`).
    public static let landmarkRadius: Double = 50
    /// How far a landmark's centre stands from the nearest centreline point: its footprint stays clear of the
    /// road, the grass and the invisible wall at the grass's edge.
    public static func landmarkClearance(_ track: Track) -> Double {
        track.halfWidth + RacePhysics.grassWidth + 22 + landmarkRadius
    }

    /// The landmarks for a circuit: about every `landmarkSpacing` units, alternating sides, just past the grass,
    /// never near another part of the road, a bridge, a ramp, a hill or the start, picked deterministically from
    /// `seed`. They stand on the cloth (y = 0).
    public static func landmarks(_ course: RaceCourse, bridges: [Double], seed: Int) -> [Landmark] {
        let track = course.track
        let length = track.length
        guard length > 0 else { return [] }
        var rng = SceneryRandom(seed: UInt64(bitPattern: Int64(seed) &* 31 &+ 7))
        var out: [Landmark] = []
        var d = 340.0
        var side = rng.next() < 0.5 ? -1 : 1
        while d < length - 220 {
            defer { d += landmarkSpacing * (0.85 + rng.next() * 0.3); side = -side }
            let roll = rng.next()
            // Clear of bridges, of ramps and their run-ups, and of a hill's raised loaf (its crust sides reach the
            // grass), each by its own length.
            guard bridges.allSatisfy({ abs($0 - d) > 240 }),
                  course.features.allSatisfy({ abs($0.distance - d) > $0.halfSize.length + ($0.kind == .hill ? 160 : 120) })
            else { continue }
            let pose = track.pose(atDistance: d)
            let right = Vec2(angle: pose.heading).perpendicular
            let clearance = landmarkClearance(track)
            // This side, or the other if another stretch of road (a hairpin, a parallel straight) passes close by.
            for s in [side, -side] {
                let p = pose.position + right * (Double(s) * (clearance + 6))
                let near = track.closestPoint(to: p)
                guard near.distance >= clearance else { continue }
                let toRoad = near.point - p
                out.append(Landmark(pick: Int(roll * Double(landmarkKinds)) % landmarkKinds, position: p,
                                    facing: atan2(toRoad.x, toRoad.y), side: s, distance: d))
                break
            }
        }
        return out
    }
}

/// Tiny deterministic generator for scenery placement (the same layout on every phone, every race).
struct SceneryRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    /// A uniform value in `[0, 1)`.
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}
