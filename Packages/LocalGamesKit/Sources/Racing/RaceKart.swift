import Foundation
import RealtimeKit

/// Everything about a kart beyond where it is and how fast it goes: drift charge, boosts, spin-outs, bump wobble and
/// knockback. It lives next to the `CarState` in the shared physics (`RacePhysics.step`), so the host and the
/// client's prediction run exactly the same rules; the public snapshot carries it (`Racing.CarView`), so the
/// prediction restarts from the host's numbers on every snapshot. Counters are in simulation steps (1/30 s).
public struct KartState: Codable, Hashable, Sendable {
    /// Steps spent in the current drift (0 when not drifting).
    public var drift: Int = 0
    /// Which way the kart is drifting: -1 left, +1 right, 0 not drifting.
    public var driftSide: Int = 0
    /// Steps of boost left (drift mini-boost, boost pad, Pepper Puff or rocket start).
    public var boost: Int = 0
    /// Steps of Toaster Rocket left (faster than a boost, and nothing can spin the kart out).
    public var rocket: Int = 0
    /// Steps of spin-out left (hit by an item): no control, losing speed, nose wobbling.
    public var spin: Int = 0
    /// Steps of syrup left: top speed cut while it drips off.
    public var sticky: Int = 0
    /// Steps of bump wobble left (after a knock from another kart).
    public var wobble: Int = 0
    /// Knockback velocity (units/s) on top of the kart's own motion; it fades quickly.
    public var push: Vec2 = .zero
    /// Steps left to let go of the brake for a rocket start (set at "GO" for karts holding the brake).
    public var launch: Int = 0

    public init() {}

    /// A kart with nothing going on.
    public static let none = KartState()

    /// The drift charge tier reached so far (0 none, 1–3).
    public var driftTier: Int { RaceKart.tier(forDrift: drift) }
    /// True while any kind of boost is pushing the kart.
    public var isBoosting: Bool { boost > 0 || rocket > 0 }
}

/// Kart tuning shared by the physics, the host, the bots and the views.
public enum RaceKart {
    // MARK: Drift

    /// Steering at least this hard (either way) at speed starts a drift.
    public static let driftStartSteer: Double = 0.7
    /// A drift keeps going while the steering stays this far over to the same side.
    public static let driftHoldSteer: Double = 0.3
    /// Slowest speed a drift starts or continues at.
    public static let driftMinSpeed: Double = 140
    /// While drifting the kart turns this much more sharply. Kept at 1 on purpose: a held turn becomes a drift on its
    /// own, so a tighter drift would push casual thumbs wide (SteeringFeelTests). A drift is about the mini-boost...
    public static let driftTurnBonus: Double = 1.0
    /// ...but scrubs off speed: its top speed drops to this share (the mini-boost gives it back with interest).
    public static let driftSpeedFactor: Double = 0.88
    /// Drift steps needed for each charge tier (blue, orange, purple sparks).
    public static let driftTierSteps: [Int] = [20, 40, 66]
    /// Boost steps given when a drift of each tier is let go.
    public static let driftBoostSteps: [Int] = [12, 21, 30]

    /// The charge tier (0 none, 1–3) after `steps` of drifting.
    public static func tier(forDrift steps: Int) -> Int {
        driftTierSteps.lastIndex(where: { steps >= $0 }).map { $0 + 1 } ?? 0
    }

    // MARK: Boosts

    /// Top speed and acceleration while boosting.
    public static let boostSpeed: Double = 300
    public static let boostAcceleration: Double = 420
    /// Top speed and acceleration of the Toaster Rocket.
    public static let rocketSpeed: Double = 340
    public static let rocketAcceleration: Double = 650
    /// The fastest any kart can ever go (the rocket).
    public static var topSpeed: Double { rocketSpeed }
    /// Boost from driving over a boost pad.
    public static let padBoostSteps = 24
    /// Boost from a Pepper Puff.
    public static let pepperBoostSteps = 45
    /// Toaster Rocket length.
    public static let rocketSteps = 75
    /// Rocket start: a kart holding the brake at "GO" has this many steps to let go of it...
    public static let launchWindowSteps = 12
    /// ...and gets this much boost if it does.
    public static let launchBoostSteps = 36

    // MARK: Hits and bumps

    /// Spin-out length after an item hit (0.8 s).
    public static let spinSteps = 24
    /// A spinning kart slows down to this speed (it does not stop dead)...
    public static let spinFloorSpeed: Double = 60
    /// ...at this rate (units/s²).
    public static let spinDeceleration: Double = 420
    /// How far the nose swings either way during a spin-out (radians; the views add a full twirl on top).
    public static let spinWobble: Double = 0.45
    /// Syrup: top speed is cut to this fraction for `stickySteps`.
    public static let stickySpeedFactor: Double = 0.55
    public static let stickySteps = 45
    /// Bump wobble length and swing.
    public static let wobbleSteps = 10
    public static let bumpWobble: Double = 0.14
    /// Knockback velocity kept per step (it fades over about a third of a second).
    public static let pushDecay: Double = 0.86
    /// Knockback never exceeds this (units/s).
    public static let maxPush: Double = 260

    /// The car tuning for a kart in state `kart` (boosts raise the top speed, syrup cuts it, drifting turns
    /// harder).
    public static func params(for kart: KartState) -> CarParams {
        var p = RacePhysics.params
        if kart.rocket > 0 {
            p.maxSpeed = rocketSpeed
            p.acceleration = rocketAcceleration
        } else if kart.boost > 0 {
            p.maxSpeed = boostSpeed
            p.acceleration = boostAcceleration
        }
        if kart.sticky > 0 && kart.rocket == 0 { p.maxSpeed *= stickySpeedFactor }
        if kart.driftSide != 0 {
            p.turnRate *= driftTurnBonus
            p.maxSpeed *= driftSpeedFactor
        }
        return p
    }

    /// The heading swing of a wobble `total` steps long with `left` steps to go (0 at both ends).
    static func wobbleOffset(left: Int, total: Int, amplitude: Double, cycles: Double) -> Double {
        guard left > 0, total > 0 else { return 0 }
        let t = Double(total - min(left, total)) / Double(total)
        return amplitude * sin(2 * Double.pi * cycles * t) * (1 - t)
    }
}

// MARK: - Items

/// The things a kart can pick up from a gift-wrapped sugar cube. All original kitchen-table inventions.
public enum RaceItem: Int, Codable, CaseIterable, Sendable, Hashable {
    /// A sneeze of pepper: a short burst of speed.
    case pepperPuff = 1
    /// A wobbly jelly bubble: blocks the next hit for a while and makes the kart heavier in bumps.
    case jellyShield = 2
    /// A marble dropped behind: the next kart to roll over it spins out.
    case marbleDrop = 3
    /// A cork popped forward along the road: it curves toward the next kart ahead and spins it out.
    case corkShot = 4
    /// A cloud of syrup that rains on the race leader and slows them right down.
    case syrupStorm = 5
    /// Pop up out of the toaster: a long, extra-fast boost nothing can stop. Mostly for karts at the back.
    case toasterRocket = 6

    public var name: String {
        switch self {
        case .pepperPuff: return "Pepper Puff"
        case .jellyShield: return "Jelly Shield"
        case .marbleDrop: return "Marble Drop"
        case .corkShot: return "Cork Shot"
        case .syrupStorm: return "Syrup Storm"
        case .toasterRocket: return "Toaster Rocket"
        }
    }

    /// SF Symbol for the HUD button.
    public var symbol: String {
        switch self {
        case .pepperPuff: return "wind"
        case .jellyShield: return "shield.lefthalf.filled"
        case .marbleDrop: return "circle.circle.fill"
        case .corkShot: return "scope"
        case .syrupStorm: return "cloud.drizzle.fill"
        case .toasterRocket: return "flame.fill"
        }
    }

    /// What it does, in a few words (HUD and rules).
    public var blurb: String {
        switch self {
        case .pepperPuff: return "Quick burst of speed"
        case .jellyShield: return "Blocks the next hit"
        case .marbleDrop: return "Drops a marble behind you"
        case .corkShot: return "Fires at the kart ahead"
        case .syrupStorm: return "Slows down the leader"
        case .toasterRocket: return "Huge unstoppable boost"
        }
    }

    /// Chances (out of 100) of each item from a box, by where the kart is in the race: the leader gets
    /// defensive items, the back of the pack gets the big catch-up ones.
    public static func odds(place: Int, of cars: Int) -> [(item: RaceItem, weight: Int)] {
        let f = cars > 1 ? Double(min(max(place, 1), cars) - 1) / Double(cars - 1) : 0
        if f < 0.34 {
            return [(.marbleDrop, 35), (.jellyShield, 30), (.pepperPuff, 20), (.corkShot, 15)]
        } else if f < 0.67 {
            return [(.pepperPuff, 25), (.corkShot, 25), (.marbleDrop, 15), (.jellyShield, 15), (.syrupStorm, 15),
                    (.toasterRocket, 5)]
        }
        return [(.pepperPuff, 25), (.syrupStorm, 20), (.toasterRocket, 25), (.corkShot, 20), (.jellyShield, 10)]
    }
}

// MARK: - Course layout

/// A boost pad painted on the road: drive over it for a burst of speed.
public struct BoostPad: Hashable, Sendable {
    /// Centreline distance of its middle.
    public let distance: Double
    /// Sideways offset from the centreline (positive = right of travel).
    public let lateral: Double
    public let center: Vec2
    /// Direction of travel over it.
    public let heading: Double

    /// Half its length along the road and half its width across.
    public static let halfLength: Double = 28
    public static let halfWidth: Double = 22

    /// True when a kart centred at `p` is on the pad.
    public func contains(_ p: Vec2) -> Bool {
        let local = p - center
        let f = Vec2(angle: heading)
        return abs(local.dot(f)) <= Self.halfLength && abs(local.dot(f.perpendicular)) <= Self.halfWidth
    }
}

/// Where an item box sits (it disappears when driven through and comes back a little later).
public struct ItemBoxSpot: Hashable, Sendable {
    public let distance: Double
    public let lateral: Double
    public let center: Vec2

    /// Pickup reach: a kart whose centre comes this close takes the box.
    public static let reach: Double = RacePhysics.carRadius + 10
}

/// A circuit plus its boost pads and item boxes. The host places them once per circuit (`init(id:track:)`,
/// deterministically from the track alone) and sends them along with the road (`RaceCircuit`); every phone then
/// builds its course from what it received (`course(for:)`), so pads and boxes sit in the same spots everywhere.
public final class RaceCourse: Sendable {
    public let id: RaceTrackID
    public let track: Track
    public let pads: [BoostPad]
    public let boxes: [ItemBoxSpot]
    /// The circuit this course was built from (nil for courses placed straight on a track).
    public let circuit: RaceCircuit?

    /// Item boxes in a row across the road, at these offsets.
    public static let boxLaterals: [Double] = [-42, 0, 42]
    /// Steps before a taken box comes back (2.5 s).
    public static let boxRespawnSteps = 75

    /// A course with pads and boxes placed for `track` (seeded by `id`). Distances and offsets are kept to a
    /// tenth of a unit, as they are sent.
    public init(id: RaceTrackID, track: Track) {
        self.id = id
        self.track = track
        var rng = TrackRandom(seed: UInt64(bitPattern: Int64(id.wireValue)) &* 0x2545_F491_4F6C_DD1D ^ 0xB005_7ED0)
        let pads = Self.placePads(track, rng: &rng)
        self.pads = pads
        self.boxes = Self.placeBoxes(track, avoiding: pads, rng: &rng)
        self.circuit = nil
    }

    /// A bare course on `track`: no pads, no boxes (plain driving, e.g. for physics tests).
    public init(bare track: Track) {
        self.id = .classic(0)
        self.track = track
        self.pads = []
        self.boxes = []
        self.circuit = nil
    }

    /// The course exactly as `circuit` describes it: its road, and its pads and boxes where it puts them.
    public init(circuit: RaceCircuit) {
        let track = Track(circuit.points, halfWidth: circuit.halfWidth)
        self.id = circuit.id
        self.track = track
        self.pads = circuit.pads.map { spot in
            let pose = track.pose(atDistance: spot.distance, lateralOffset: spot.lateral)
            return BoostPad(distance: spot.distance, lateral: spot.lateral, center: pose.position, heading: pose.heading)
        }
        self.boxes = circuit.boxes.map { spot in
            ItemBoxSpot(distance: spot.distance, lateral: spot.lateral,
                        center: track.pose(atDistance: spot.distance, lateralOffset: spot.lateral).position)
        }
        self.circuit = circuit
    }

    /// The course for any circuit as built on this phone (`RaceCircuit.local`; cached).
    public static func course(_ id: RaceTrackID) -> RaceCourse {
        course(for: RaceCircuit.local(id))
    }

    /// The course for `circuit` (cached, so the host, the bots and every view share one copy).
    public static func course(for circuit: RaceCircuit) -> RaceCourse {
        cache.course(for: circuit)
    }

    private static let cache = CourseCache(capacity: 16)

    /// Index of the pad a kart centred at `p` is on, if any.
    public func pad(at p: Vec2) -> Int? {
        pads.firstIndex { $0.contains(p) }
    }

    // MARK: Placement

    /// Up to three pads on straight-ish road (straight for a while either side), spread round the lap and kept
    /// clear of the starting grid.
    static func placePads(_ track: Track, rng: inout TrackRandom) -> [BoostPad] {
        let length = track.length
        let bendiness = bendiness(track)
        let ds = length / Double(bendiness.count)
        var pads: [BoostPad] = []
        for target in [0.17, 0.46, 0.74] {
            let want = (target + rng.double(-0.04...0.04)) * length
            let lateral = [-34.0, 0, 34][rng.int(0...2)]
            // The straightest spot near the target (the nearest one among equally straight spots).
            var best: (d: Double, k: Double)?
            for i in bendiness.indices {
                let d = Double(i) * ds
                guard abs(d - want) <= 0.15 * length, d > 320, d < length - 220 else { continue }
                let k = bendiness[i] + abs(d - want) * 1e-7
                if k < best?.k ?? .infinity { best = (d, k) }
            }
            guard let found = best?.d, let k = best?.k, k < 1 / 600.0 else { continue }
            let d = RaceCircuit.quantized(found)   // as sent
            guard pads.allSatisfy({ abs($0.distance - d) > length / 6 }) else { continue }
            let pose = track.pose(atDistance: d, lateralOffset: lateral)
            pads.append(BoostPad(distance: d, lateral: lateral, center: pose.position, heading: pose.heading))
        }
        return pads
    }

    /// Two or three rows of three boxes, spread round the lap, away from the grid and from the pads.
    static func placeBoxes(_ track: Track, avoiding pads: [BoostPad], rng: inout TrackRandom) -> [ItemBoxSpot] {
        let length = track.length
        let rows: [Double] = length < 5000 ? [0.32, 0.7] : [0.3, 0.58, 0.84]
        var boxes: [ItemBoxSpot] = []
        for row in rows {
            var d = (row + rng.double(-0.03...0.03)) * length
            for pad in pads where abs(pad.distance - d) < 160 { d = pad.distance + 200 }
            d = RaceCircuit.quantized(min(max(d, 360), length - 260))   // as sent
            for lateral in boxLaterals {
                boxes.append(ItemBoxSpot(distance: d, lateral: lateral,
                                         center: track.pose(atDistance: d, lateralOffset: lateral).position))
            }
        }
        return boxes
    }

    /// For evenly spaced points every ~30 units round the lap: the tightest curvature from 60 behind to 300 ahead
    /// (0 on a straight).
    static func bendiness(_ track: Track) -> [Double] {
        let n = max(40, Int((track.length / 30).rounded()))
        let points = track.centerline.sample(count: n)
        let k = TrackGenerator.curvatures(points)
        let ds = track.length / Double(n)
        let behind = Int((60 / ds).rounded(.up)), ahead = Int((300 / ds).rounded(.up))
        return (0..<n).map { i in (-behind...ahead).reduce(0) { max($0, abs(k[((i + $1) % n + n) % n])) } }
    }
}

/// The courses built recently, keyed by circuit checksum (a hit is double-checked against the whole circuit).
/// Thread-safe; building happens outside the lock.
final class CourseCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [RaceCourse] = []
    let capacity: Int

    init(capacity: Int) { self.capacity = max(1, capacity) }

    func course(for circuit: RaceCircuit) -> RaceCourse {
        if let hit = lookup(circuit) { return hit }
        let made = RaceCourse(circuit: circuit)
        lock.lock()
        defer { lock.unlock() }
        if let i = entries.firstIndex(where: { $0.circuit == circuit }) { return entries[i] }   // built twice
        entries.append(made)
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        return made
    }

    private func lookup(_ circuit: RaceCircuit) -> RaceCourse? {
        lock.lock()
        defer { lock.unlock() }
        guard let i = entries.firstIndex(where: { $0.circuit?.key == circuit.key && $0.circuit == circuit }) else {
            return nil
        }
        let course = entries.remove(at: i)
        entries.append(course)
        return course
    }
}
