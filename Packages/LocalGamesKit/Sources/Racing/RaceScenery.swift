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
    /// The scattered props' middles stand up to the rail + 280 (`scatter`), and their whole footprints are kept
    /// at least `scatterClothGap` inside this.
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

    // MARK: Scattered props

    /// One piece of set dressing scattered on the cloth beyond the rails: kitchen garnish (`Race3DScene.makeGarnish`:
    /// a carrot, a produce board, cutlery, a cherry tomato, a cookie, a lemon, a plate or a bowl) or one of the
    /// circuit theme's props (`Race3DScene.makeProp`). It stands on the cloth (y = 0).
    public struct ScatterProp: Equatable, Sendable {
        /// Where it stands (2D world).
        public let position: Vec2
        /// Kitchen garnish rather than a theme prop.
        public let garnish: Bool
        /// Which one, 0..<1, as the builders read it.
        public let pick: Double
        /// Its uniform scale.
        public let scale: Double
        /// Its turn about +Y, radians.
        public let spin: Double
        /// Its footprint's radius in the world (scale included), however it is turned.
        public let radius: Double
    }

    /// Clear cloth kept between a scattered prop's footprint and the outer face of the guard rail.
    public static let scatterRailGap: Double = 12
    /// Clear cloth kept between a scattered prop's footprint and the cloth's edge.
    public static let scatterClothGap: Double = 5
    /// Clear cloth kept between two things standing on it.
    public static let scatterGap: Double = 4
    /// A hill's raised loaf of cloth reaches this far beyond the rail's inner face (`Race3DScene.makeTrack`).
    public static let loafReach: Double = 60

    /// The footprint radius, unscaled, of the prop `Race3DScene` builds for `garnish` / `pick` on a circuit dressed
    /// with `theme` props: the farthest any part reaches from its origin, from the kit's sizes at the counter-top
    /// scale the race uses (crockery and cutlery 4.5 units per cm, food 5, the cherry tomato 8). Keep in step with
    /// `Race3DScene.makeGarnish` and `makeProp`.
    public static func scatterRadius(garnish: Bool, pick: Double, theme: RaceTheme.Props) -> Double {
        let crockery = 4.5, food = 5.0
        if garnish {
            switch Int(pick * 10) {
            case 0: return 12                          // a carrot on end (cone radius 10, its leaves)
            case 1: return produceBoardRadius          // a chopping board with broccoli and a tomato
            case 2: return 9.4 * crockery              // a fork, 19 cm
            case 3: return 8.5 * crockery              // a spoon, 18 cm
            case 4: return 10.75 * crockery            // a knife, 22 cm
            case 5: return 1.6 * 8                     // a cherry tomato and its leaves
            case 6: return 3.5 * food                  // a cookie, 7 cm
            case 7: return 4.05 * food                 // a lemon, 8 cm long
            case 8: return 13 * crockery               // a plate, 26 cm
            default: return 7.5 * crockery             // a bowl, 15 cm
            }
        }
        switch theme {
        case .trees: return pick < 0.6 ? 6.3 * crockery : produceBoardRadius   // a potted herb, or a board
        case .cups: return 7.5 * crockery              // a mug (with its handle) or a teacup's saucer
        case .blocks: return 27                        // up to three 30-unit blocks, a little offset
        case .books: return 42                         // four books standing in a row
        case .bubbles: return 41                       // three bubbles
        case .candy: return 15                         // a lollipop
        }
    }

    /// A 40 x 28 cm chopping board at 4.5 units per cm: half its diagonal.
    private static let produceBoardRadius = (20.0 * 20 + 14 * 14).squareRoot() * 4.5

    /// The scattered props for a circuit, deterministic per `seed` (the same on every phone): about every 110 units
    /// along the lap, on either side, between 80 and 280 beyond the rail, and only where the whole footprint (not
    /// just its middle) stays on the cloth, clear of the rail, a hill's raised loaf, the landmarks, the spice rows
    /// and stacks, the bridges' feet and the whisk's handle, and every prop placed before it. A big prop that would
    /// poke over the rail (a chopping board is 220 across at full scale) is moved out until it clears, and one
    /// that would hang off the cloth is moved in; one that still doesn't fit is left out.
    ///
    /// The random draws and the old rules (a middle more than 70 beyond the rail and more than 120 from a landmark
    /// or a trackside spot) are as they were when this lived in `Race3DScene.addProps`, so a prop that already
    /// fitted stands exactly where it did; the footprint rules only move or drop the ones that didn't.
    public static func scatter(_ course: RaceCourse, props theme: RaceTheme.Props, bridges: [Double],
                               landmarks: [Landmark], trackside: [RaceTrackShape.Trackside],
                               seed: Int) -> [ScatterProp] {
        let track = course.track
        let length = track.length
        guard length > 0 else { return [] }
        let rail = RaceTrackShape.railInner(halfWidth: track.halfWidth)
        // The old rule for a prop's middle (past the spice rows and stacks), kept so no prop stands closer in
        // than it used to.
        let middleMin = rail + 70
        let footprintMin = rail + RaceTrackShape.railThickness + scatterRailGap
        let footprintMax = clothReach - scatterClothGap
        var blocked = scatterKeepOuts(course, bridges: bridges, landmarks: landmarks, trackside: trackside)
        // The old breathing room round each landmark and trackside spot (a prop's middle more than 120 from
        // theirs), kept so the big things beside the road still stand on their own.
        let breathingRoom = landmarks.map(\.position) + trackside.map(\.position)
        let loaf = loafPoints(course)
        var rng = SceneryRandom(seed: UInt64(bitPattern: Int64(seed) &+ 1) &* 0x9E37_79B9)
        var out: [ScatterProp] = []
        var distance = 0.0
        while distance < length {
            let pose = track.pose(atDistance: distance)
            let forward = Vec2(angle: pose.heading), right = forward.perpendicular
            for side in [-1.0, 1.0] where rng.next() < 0.6 {
                let offset = side * (rail + 80 + rng.next() * 200)
                var p = pose.position + right * offset + forward * ((rng.next() - 0.5) * 60)
                let scale = 0.85 + rng.next() * 0.4
                let pick = rng.next(), garnishRoll = rng.next(), spin = rng.next()
                var near = track.closestPoint(to: p)
                guard near.distance > middleMin else { continue }
                let garnish = garnishRoll < 0.34
                let r = scatterRadius(garnish: garnish, pick: pick, theme: theme) * scale
                let lo = max(middleMin, footprintMin + r), hi = footprintMax - r
                guard lo <= hi else { continue }
                if near.distance < lo || near.distance > hi {
                    // Move it straight out from (or in toward) the road until the whole footprint fits.
                    let away = p - near.point
                    guard away.length > 1e-6 else { continue }
                    let target = near.distance < lo ? lo + 0.5 : hi - 0.5
                    p = near.point + away.normalized * target
                    near = track.closestPoint(to: p)
                    guard near.distance >= lo, near.distance <= hi else { continue }
                }
                let clearOfLoaf = loaf.allSatisfy { $0.distance(to: p) >= rail + loafReach + scatterGap + r }
                let clearOfOthers = blocked.allSatisfy { $0.centre.distance(to: p) >= $0.radius + r + scatterGap }
                let roomy = breathingRoom.allSatisfy { $0.distance(to: p) > landmarkRadius + 70 }
                guard clearOfLoaf, clearOfOthers, roomy else { continue }
                out.append(ScatterProp(position: p, garnish: garnish, pick: pick, scale: scale, spin: spin * 6.28,
                                       radius: r))
                blocked.append((p, r))
            }
            distance += 110
        }
        return out
    }

    /// Everything else standing on the cloth beside the road, as footprint circles: the landmarks, each spice jar
    /// and stack, the bridges' feet (the fork's cheese blocks, the whisk's wire ends and collar) and the whisk's
    /// handle lying on the cloth on the road's right (`Race3DScene.addBridges`, `RaceTrackside.whiskArch`).
    static func scatterKeepOuts(_ course: RaceCourse, bridges: [Double], landmarks: [Landmark],
                                trackside: [RaceTrackShape.Trackside]) -> [(centre: Vec2, radius: Double)] {
        let track = course.track
        let rail = RaceTrackShape.railInner(halfWidth: track.halfWidth)
        var out: [(centre: Vec2, radius: Double)] = landmarks.map { ($0.position, landmarkRadius) }
        for spot in trackside {
            switch spot.kind {
            case .spiceRow:
                let forward = Vec2(angle: spot.heading)
                let half = Double(spot.count - 1) * RaceTrackShape.jarSpacing / 2
                for k in 0..<spot.count {
                    out.append((spot.position + forward * (Double(k) * RaceTrackShape.jarSpacing - half),
                                RaceTrackShape.jarRadius))
                }
            case .mugStack, .plateStack:
                out.append((spot.position, RaceTrackShape.stackRadius))
            }
        }
        for (index, d) in bridges.enumerated() {
            let pose = track.pose(atDistance: d)
            let right = Vec2(angle: pose.heading).perpendicular
            for side in [-1.0, 1.0] { out.append((pose.position + right * (side * (rail + 20)), 30)) }
            if index.isMultiple(of: 2) {
                // The whisk's 110-long wooden handle, from 28 to 138 beyond the rail on the right.
                for k in 0...5 { out.append((pose.position + right * (rail + 28 + Double(k) * 22), 12)) }
            }
        }
        return out
    }

    /// Points along the centreline where a hill lifts the road (every 20 units): the raised loaf of cloth reaches
    /// `loafReach` beyond the rail from each.
    static func loafPoints(_ course: RaceCourse) -> [Vec2] {
        let track = course.track
        let length = track.length
        guard length > 0 else { return [] }
        var out: [Vec2] = []
        for hill in course.features where hill.kind == .hill {
            let steps = Int((CourseFeature.hillHalfSpan / 20).rounded(.up))
            for k in -steps...steps {
                var d = (hill.distance + Double(k) * 20).truncatingRemainder(dividingBy: length)
                if d < 0 { d += length }
                if course.roadHeight(atDistance: d) > 0.01 { out.append(track.point(atDistance: d)) }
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

// MARK: - Camera framing

/// The chase camera's framing, the countdown's grid shot, and where other racers' name cards may show, as pure
/// maths (unit-tested in `RaceSceneryTests`; `Race3DScene` draws with it). Distances are scene units with my kart at
/// the origin facing +x, heights above the track's deck; angles are horizontal fields of view in degrees.
///
/// Worked framing (the kart's box is 30 long, 20 wide over the wheels, 21 tall to the helmet), with the
/// horizontal field of view of 84 the landscape rigs use:
///
/// - 852 x 393 pt (iPhone 15 to 17 Pro sideways): vertical field 2 atan(tan 42 x 393 / 852) = 45 degrees, and
///   473 pt per unit at distance 1.
/// - 667 x 375 pt (iPhone SE sideways): vertical field 2 atan(tan 42 x 375 / 667) = 54 degrees, 370 pt per unit.
///
/// The grid shot (94 back, 46 up, looking 65 ahead) puts the whole kart box between 46% and 83% of the way down
/// the 852 screen (181 to 326 pt) and 47% to 77% on the 667 one (176 to 289 pt): under the HUD row (96 pt) and the
/// 88 pt numeral hanging from it, and above the one-line coaching caption (bottom 8 pt plus 21 pt safe area plus
/// about 30 pt tall: it starts at 334 pt on the 852 screen and 337 pt on the 667 one). The chase rig (74 back,
/// 38 up, 90 ahead) has the kart box at 48% to 96%, which is why the countdown does not use it.
public enum RaceFraming {
    /// One camera placement behind the focus kart.
    public struct Rig: Equatable, Sendable {
        /// Distance behind the kart, height above the deck, and how far ahead of the kart the camera looks.
        public var back: Double
        public var height: Double
        public var lookAhead: Double
        /// Horizontal field of view at rest, and how much it widens at top speed.
        public var fov: Double
        public var speedFOV: Double

        public init(back: Double, height: Double, lookAhead: Double, fov: Double, speedFOV: Double) {
            self.back = back
            self.height = height
            self.lookAhead = lookAhead
            self.fov = fov
            self.speedFOV = speedFOV
        }

        /// Straight-line blend from `self` (t = 0) to `other` (t = 1).
        public func mixed(with other: Rig, _ t: Double) -> Rig {
            let t = min(max(t, 0), 1)
            func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
            return Rig(back: mix(back, other.back), height: mix(height, other.height),
                       lookAhead: mix(lookAhead, other.lookAhead), fov: mix(fov, other.fov),
                       speedFOV: mix(speedFOV, other.speedFOV))
        }

        /// Degrees the camera looks down at its target (4 above the deck).
        public var pitch: Double { atan2(height - 4, back + lookAhead) * 180 / .pi }
    }

    /// Phone held upright: high and close enough that my kart and both kerbs stay in frame on a narrow screen.
    public static let chaseTall = Rig(back: 70, height: 45, lookAhead: 60, fov: 74, speedFOV: 10)
    /// Phone held sideways: lower and further back, looking further up the road (see `RaceFraming`).
    public static let chaseWide = Rig(back: 74, height: 38, lookAhead: 90, fov: 84, speedFOV: 8)
    /// The countdown's grid shot (sideways): a little higher and further back with my kart lifted clear of the
    /// coaching caption. Racers behind me, which would stand between this camera and my kart, are hidden while it
    /// is used (`rivalOpacity`).
    public static let gridWide = Rig(back: 94, height: 46, lookAhead: 65, fov: 84, speedFOV: 0)
    /// Seconds after Go that the grid shot takes to ease into the chase camera.
    public static let handOff: Double = 1.2

    /// The horizontal field of view for `rig` with my kart at `speedFraction` of top speed (a boost takes it up to
    /// 1.25) on a `width` x `height` view: the speed kick widens the view as the kart gets going, and is left out
    /// entirely with Reduce Motion on (docs/ART_DIRECTION.md 7, "no FOV kick").
    ///
    /// The kick is capped so the *vertical* field of view (the axis the art direction states fields of view in)
    /// never grows by more than `AppTheme.Motion.maxFOVKick` (6 degrees) over the rig's rest view, speed and
    /// boost together. Below the cap the kick is the same straight line in speed as before; above it, it holds.
    /// Uncapped, the sideways rig (84 + 8 at top speed, 84 + 10 boosting) adds about 6.7 and 8.5 degrees
    /// vertically on a 667 x 375 iPhone SE and 6.1 and 7.6 on an 852 x 393 phone; capped, both hold at 6
    /// (horizontal 84 -> about 91.2 on the SE). A view with no size yet keeps the plain kick, capped at 6
    /// horizontally.
    public static func fov(_ rig: Rig, speedFraction: Double, reduceMotion: Bool, width: Double,
                           height: Double) -> Double {
        guard !reduceMotion, speedFraction.isFinite else { return rig.fov }
        let kicked = rig.fov + rig.speedFOV * min(max(speedFraction, 0), 1.25)
        let cap = Double(AppTheme.Motion.maxFOVKick)
        guard width > 0, height > 0, width.isFinite, height.isFinite else { return min(kicked, rig.fov + cap) }
        let ceiling = horizontalFOV(vertical: verticalFOV(horizontal: rig.fov, width: width, height: height) + cap,
                                    width: width, height: height)
        return min(kicked, ceiling)
    }

    /// The vertical field of view (degrees) of a horizontal one on a `width` x `height` view.
    public static func verticalFOV(horizontal: Double, width: Double, height: Double) -> Double {
        2 * atan(tan(horizontal / 2 * .pi / 180) * height / width) * 180 / .pi
    }

    /// The horizontal field of view (degrees) of a vertical one on a `width` x `height` view.
    public static func horizontalFOV(vertical: Double, width: Double, height: Double) -> Double {
        2 * atan(tan(vertical / 2 * .pi / 180) * width / height) * 180 / .pi
    }

    // MARK: Start gantry

    /// The start gantry's chequered ribbon, strung between two posts across the start line: its bottom and top
    /// edges above the road (the gantry stands on the road's base, `RaceTrackShape.deckTop` under the deck the
    /// camera heights are measured from), and its thickness along the road.
    ///
    /// Why here: the grid shot's eye is 48.4 above the road base, and anything at that height sits on one line
    /// across the screen however far away it is. The old banner on a thick beam (45.5 to 54.5) ran across the
    /// whole screen from about 50 to 80 pt down on an 852 x 393 phone, straight behind the HUD cards (they end
    /// about 56 pt down). A thin ribbon from 46.8 to 50.6 lands 62 to 78 pt down on the 852 screen and 82 to 95 pt
    /// on the 667 x 375 one, for every grid slot from pole (26 behind the line) to sixth (111 behind): under the
    /// HUD cards and well above the countdown numeral (its digits start about 126 pt down). It cannot go below the
    /// camera: the camera passes the gantry after Go at 40.7 (a normal start) to 44.7 (a rocket start from pole,
    /// part way through the hand-off), so the ribbon's bottom keeps 2 clear of that. Unit-tested in
    /// `RaceSceneryTests`.
    public static let ribbonBottom: Double = 46.8
    public static let ribbonTop: Double = 50.6
    public static let ribbonDepth: Double = 1.2

    /// How far the camera has moved from the grid shot (0) to the chase camera (1).
    public static func chaseBlend(countingDown: Bool, raceTime: Double) -> Double {
        guard !countingDown else { return 0 }
        let t = min(max(raceTime / handOff, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// The rig for this moment: the grid shot during the countdown easing into the chase camera after Go
    /// (sideways only; held upright, the chase camera throughout).
    public static func rig(wide: Bool, countingDown: Bool, raceTime: Double) -> Rig {
        guard wide else { return chaseTall }
        return gridWide.mixed(with: chaseWide, chaseBlend(countingDown: countingDown, raceTime: raceTime))
    }

    // MARK: Projection

    /// A point on screen (points from the top-left), and how far in front of the camera it is.
    public struct ScreenPoint: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var depth: Double
    }

    /// Where world point `p` lands on a `width` x `height` screen for a camera at `eye` looking at `target` with
    /// horizontal field of view `fov` (degrees), or nil when it is behind the camera. World axes: y up.
    public static func project(_ p: (x: Double, y: Double, z: Double), eye: (x: Double, y: Double, z: Double),
                               target: (x: Double, y: Double, z: Double), fov: Double, width: Double,
                               height: Double) -> ScreenPoint? {
        var f = (target.x - eye.x, target.y - eye.y, target.z - eye.z)
        let fl = (f.0 * f.0 + f.1 * f.1 + f.2 * f.2).squareRoot()
        guard fl > 1e-9 else { return nil }
        f = (f.0 / fl, f.1 / fl, f.2 / fl)
        // right = forward x up, up' = right x forward.
        var r = (-f.2, 0.0, f.0)
        let rl = (r.0 * r.0 + r.2 * r.2).squareRoot()
        guard rl > 1e-9 else { return nil }
        r = (r.0 / rl, 0, r.2 / rl)
        let u = (r.1 * f.2 - r.2 * f.1, r.2 * f.0 - r.0 * f.2, r.0 * f.1 - r.1 * f.0)
        let v = (p.x - eye.x, p.y - eye.y, p.z - eye.z)
        let depth = v.0 * f.0 + v.1 * f.1 + v.2 * f.2
        guard depth > 0.5 else { return nil }
        let x = v.0 * r.0 + v.1 * r.1 + v.2 * r.2
        let y = v.0 * u.0 + v.1 * u.1 + v.2 * u.2
        let k = pointsPerUnit(fov: fov, width: width)
        return ScreenPoint(x: width / 2 + x / depth * k, y: height / 2 - y / depth * k, depth: depth)
    }

    /// Screen points per world unit at distance 1, for horizontal field of view `fov` on a screen `width` wide.
    public static func pointsPerUnit(fov: Double, width: Double) -> Double {
        (width / 2) / tan(fov / 2 * .pi / 180)
    }

    // MARK: Name cards

    /// The screen, the safe area inside it (insets in points) and so where the HUD and the controls are.
    public struct Viewport: Equatable, Sendable {
        public var width: Double
        public var height: Double
        public var top: Double
        public var leading: Double
        public var bottom: Double
        public var trailing: Double

        public init(width: Double, height: Double, top: Double = 0, leading: Double = 0, bottom: Double = 0,
                    trailing: Double = 0) {
            self.width = width
            self.height = height
            self.top = top
            self.leading = leading
            self.bottom = bottom
            self.trailing = trailing
        }
    }

    /// The HUD row along the top of the safe area (`RaceControls.topBand`, 96) plus a margin.
    public static let hudBand: Double = 100
    /// Nothing shows below this far above the safe area's bottom: the steering arrows (88 pt plus 16 of padding),
    /// the halves' corner badges, and my own kart.
    public static let lowBand: Double = 124
    /// The block of controls in the bottom-trailing corner, from the safe area's bottom-trailing corner: Drift
    /// (108), Brake (112) and the gaps (14 + 8) across, the item button (64) over Drift (108) and the gaps
    /// (12 + 8) up, with 8 to spare. It covers the halves scheme's item button (84 x 52 over a 56 badge) too.
    public static let controlsWidth: Double = 250
    public static let controlsHeight: Double = 200

    /// Whether a name card centred at `x`, `y` and `halfWidth` by `halfHeight` points may show: not over the HUD
    /// row, the controls in the bottom-trailing corner or the bottom band. A card already showing keeps showing
    /// until it is fully into a keep-out zone's edge; a hidden one waits until it is `margin` clear, so a card on
    /// the edge doesn't flicker.
    public static func nameCardFits(x: Double, y: Double, halfWidth: Double, halfHeight: Double, in v: Viewport,
                                    shown: Bool, margin: Double = 8) -> Bool {
        let m = shown ? 0 : margin
        let top = y - halfHeight, bottom = y + halfHeight, left = x - halfWidth, right = x + halfWidth
        // Wholly on screen, or not at all: a card cut by the screen's side edge read as a fragment. One already
        // showing may slide a quarter of its width off before it goes, so a card on the edge doesn't flicker.
        let slack = shown ? halfWidth * 0.5 : 0
        if left < -slack || right > v.width + slack { return false }
        if bottom < 0 || top > v.height { return false }
        if top < v.top + hudBand + m { return false }
        if bottom > v.height - v.bottom - lowBand - m { return false }
        let cornerX = v.width - v.trailing - controlsWidth, cornerY = v.height - v.bottom - controlsHeight
        if right > cornerX - m && bottom > cornerY - m { return false }
        return true
    }

    /// The tallest a name card gets on screen, in points: about its size at full distance on a landscape phone
    /// (33 pt), so a rival close to the camera, or any rival on an iPad's wider screen (more points per unit),
    /// wears a card the size of a phone's rather than one a fifth of the screen wide.
    public static let maxNameCardHeight: Double = 34

    /// The scale for a name card `worldHeight` units tall at `depth` from the camera: `distanceScale` (the shrink
    /// near the camera), made smaller still where the card would draw taller than `maxNameCardHeight`.
    public static func nameCardScale(distanceScale: Double, worldHeight: Double, depth: Double,
                                     pointsPerUnit k: Double) -> Double {
        guard depth > 0, worldHeight > 0, k > 0 else { return distanceScale }
        let tall = worldHeight * distanceScale * k / depth
        guard tall > maxNameCardHeight else { return distanceScale }
        return distanceScale * maxNameCardHeight / tall
    }

    /// One name card on screen, for `visibleNameCards`.
    public struct NameCardRect: Equatable, Sendable {
        public var x: Double, y: Double, halfWidth: Double, halfHeight: Double
        /// Distance from the camera: nearer cards win.
        public var depth: Double

        public init(x: Double, y: Double, halfWidth: Double, halfHeight: Double, depth: Double) {
            self.x = x
            self.y = y
            self.halfWidth = halfWidth
            self.halfHeight = halfHeight
            self.depth = depth
        }

        func overlaps(_ o: NameCardRect, gap: Double) -> Bool {
            abs(x - o.x) < halfWidth + o.halfWidth + gap && abs(y - o.y) < halfHeight + o.halfHeight + gap
        }
    }

    /// Which of `cards` show so no two overlap: the nearest first, then each farther card only where it is
    /// `gap` clear of every card already showing. Karts bunched in a pack showed a pile of cards on top of one
    /// another; now the nearest of them is named and the others wait until they spread out.
    public static func visibleNameCards(_ cards: [NameCardRect], gap: Double = 4) -> [Bool] {
        var shown = Array(repeating: false, count: cards.count)
        var placed: [NameCardRect] = []
        for i in cards.indices.sorted(by: { cards[$0].depth < cards[$1].depth }) {
            let card = cards[i]
            if placed.contains(where: { $0.overlaps(card, gap: gap) }) { continue }
            placed.append(card)
            shown[i] = true
        }
        return shown
    }

    // MARK: Other karts

    /// How solid another racer's kart is drawn: hidden during the countdown when it is behind mine (the grid shot
    /// would look through it), fading in over the first moments after Go, and see-through when it is right in front
    /// of the camera (closer than `nearFade`), so my own kart is never hidden behind a rival. `along` is how far
    /// ahead of my kart it is along my heading (negative behind), `distance` its distance from the camera.
    public static func rivalOpacity(along: Double, distance: Double, countingDown: Bool, raceTime: Double) -> Double {
        var opacity = 1.0
        if along < -behindSlack {
            if countingDown { return 0 }
            if raceTime < fadeIn { opacity = max(0, raceTime / fadeIn) }
        }
        if distance < nearFade {
            opacity = min(opacity, max(nearFloor, (distance - nearClear) / (nearFade - nearClear)))
        }
        return opacity
    }

    /// A kart more than this far behind mine counts as behind (two karts side by side never do).
    public static let behindSlack: Double = 6
    /// Seconds after Go over which the karts behind me fade in.
    public static let fadeIn: Double = 0.8
    /// Within `nearFade` of the camera a rival fades, down to `nearFloor` at `nearClear` and closer. My kart is
    /// about 80 from the chase camera, so a kart alongside mine never fades.
    public static let nearFade: Double = 66
    public static let nearClear: Double = 30
    public static let nearFloor: Double = 0.3
}

// MARK: - The track's look

/// What the toy track is made of, the same idea on every circuit: a ribbon of rolled fondant icing laid on the
/// table, edged with piped royal icing, on a base of toasted wafer biscuit (the kerb lips and the slab's sides),
/// with a gingham ribbon across it for the start line. The fondant takes the circuit theme's kerb colour as a
/// pastel, so each circuit keeps its own colour; the wafer and the icing are the same everywhere.
/// Colours only (platform independent and unit-tested); `RaceKitchen` draws them.
public enum RaceTrackLook {
    /// Toasted wafer (the kerbs and the slab's sides): darker than any fondant, so the driving surface stands out.
    public static let wafer = KitchenPalette.crust
    /// Piped royal icing along the edges: lighter than any fondant.
    public static let icing = KitchenPalette.chalk
    /// How far the fondant is softened toward cream.
    public static let pastel = 0.55

    /// The fondant colour for `theme`: the first colourful one of its kerb, second kerb and barrier colours (or
    /// strawberry) made pastel. Never grey: a grey "asphalt" theme still gets a coloured icing road.
    public static func fondant(_ theme: RaceTheme) -> HexColor {
        let candidates = [theme.kerb, theme.kerbAlt, theme.barrier].map { HexColor(red: $0.r, green: $0.g, blue: $0.b) }
        let source = candidates.first { saturation($0) >= 0.25 } ?? KitchenPalette.tomato
        return source.mixed(with: KitchenPalette.ceramic, amount: pastel)
    }

    /// Max minus min channel: 0 for greys, 1 for a pure hue.
    public static func saturation(_ c: HexColor) -> Double {
        max(c.red, c.green, c.blue) - min(c.red, c.green, c.blue)
    }
}
